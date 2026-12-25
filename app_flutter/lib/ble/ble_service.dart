/// OpenSmartBatt — BLE transport service (flutter_blue_plus).
///
/// The single object that talks to the battery over BLE. Everything above it
/// (the State controllers) consumes only its streams + methods; everything
/// below it (wire encode/decode) is the pure-Dart `protocol/` layer.
///
/// Responsibilities (live HCI capture, PROTOCOL.md §2/§3):
///   * Scan filtered on the vendor service UUID 07b9fff0-… (no name filter).
///   * Connect, discover the write char 07b9ace3-… and notify char 07b9ace4-…
///   * Enable notifications (write 01 00 to the CCCD via `setNotifyValue`).
///   * Reassemble every notification chunk into ONE byte stream
///     ([FrameReassembler]) and decode telemetry ([TelemetryDecoder]).
///   * Drive a ~1 Hz keep-alive on a tick-counted schedule (PROTOCOL.md §2):
///     `!#` on tick 1 (+ every 5th tick for a power bank), `@` every 25th tick,
///     `#` otherwise — this is what makes the battery stream telemetry (and a
///     power bank stream SOC / port state).
///   * No MTU negotiation (connect with `mtu: null`); every write and
///     keep-alive is a Write WITH response — the write characteristic does
///     not advertise Write-Without-Response (see [_writeTo]).
///
/// SAFETY: [switchMode] is generic by design (the protocol layer builds any
/// mode); the caller (controller/UI) is responsible for gating which mode
/// codes are sent. (This header used to call "mode 0x06 + auth" the release
/// and the writes Write-Without-Response. Both were wrong: the release writes
/// 0x00, 0x06 is a super-capacitor's self-check — see [switchMode] — and the
/// write type is as above. Corrected 2026-12-24.)
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import '../config/multi_link_config.dart';
import '../demo/demo.dart';
import '../models/app_settings.dart' show LinkPace;
import '../models/device_ident.dart' show shortDeviceHash;
import '../models/log_entry.dart' show LogDirection;
import '../models/telemetry_sample.dart';
import '../protocol/protocol.dart';
import 'ble_models.dart';
import 'exec_gap_tracker.dart';
import 'notify_keepalive_pacer.dart';

/// Everything that belongs to ONE BLE link, keyed by the unit it talks to.
///
/// Nothing here is new state: every field was a `BleService` field and is
/// reproduced verbatim. What changed is that they are no longer SHARED. Each
/// one has per-device semantics that a single shared instance silently
/// violates the moment a second link exists:
///
///   * [reassembler] — one byte stream per link. Feeding two peripherals'
///     notifications into one buffer splices a frame boundary from A into a
///     frame from B; the reassembler resyncs on the next 0xB8, so the damage is
///     silent dropped frames rather than an error.
///   * [decoder] — folds successive frames into ONE accumulated sample (DVOL
///     needs the last-seen VADJ). Two units share one snapshot otherwise.
///   * [keepAliveTick] — the poll schedule is per-device by definition
///     (PROTOCOL.md §2): `!#` on tick 1, `@` every 25th, and for a power bank
///     `!#` every 5th. `!#` is the only source of thirteen selectors, so a
///     shared counter does not merely skew the cadence — it means some unit
///     never gets asked.
///   * [keepAliveInFlight] — the re-entrancy guard that stops a 1 Hz timer
///     queueing a write per stalled second. Shared, one unit's hung write eats
///     another unit's tick.
///   * [epoch] / [settingUp] — the FB-39 guard is "has a NEWER connect taken
///     over the state I am about to write". With one link per unit, connecting
///     a third device must not abandon the setups of the other two.
///   * [keepAliveFailures] / [keepAliveWriteFailed] — "this link's writes are
///     not getting out". Shared, one unit's silence is reported as another's.
///
/// Deliberately private. This is the shape multi-device needs, not multi-device
/// itself.
///
/// ⚠️ It used to say "and deliberately not concurrent: today [BleService]
/// creates at most one of these at a time", and that was not true: two of these
/// could be live on ONE physical link at once, each with its own [reassembler],
/// [decoder], keep-alive schedule and write histogram — exactly the doubling
/// the per-link fields were introduced to prevent between DIFFERENT units. The
/// route in was a `_LinkState` that had been dropped from [BleService._links]
/// without being torn down; it kept its subscriptions and kept running with
/// nothing pointing at it.
///
/// That route is closed (2026-08-14): a link now leaves the map only through
/// [BleService._dropAllLinks], which tears it down in the same breath. What is
/// still true, and is why every field below is per-link rather than shared, is
/// everything above this paragraph.
class _LinkState {
  _LinkState({
    required this.deviceId,
    required this.device,
    this.session,
  });

  /// BLE remote id — the map key, and the attribution stamped on this link's
  /// packet events. Survives [device] being cleared by teardown, because a
  /// torn-down link still has to be able to say whose data it holds.
  final String deviceId;

  /// Plugin handle. Nulled by teardown (which is what "not connected" means to
  /// the single-link getters), while the rest of this object survives.
  BluetoothDevice? device;

  BluetoothCharacteristic? writeChar;
  BluetoothCharacteristic? notifyChar;
  StreamSubscription<BluetoothConnectionState>? connSub;
  StreamSubscription<List<int>>? notifySub;
  Timer? keepAlive;
  int keepAliveTick = 0;
  bool keepAliveInFlight = false;
  bool keepAliveWriteFailed = false;
  int keepAliveFailures = 0;

  /// design 0103 (multi-link experiment): when non-null the poll is
  /// deliberately throttled on this link — the keep-alive timer keeps ticking
  /// (so the exec-gap heartbeat is unchanged), only one write per
  /// [MultiLinkConfig.pausedKeepAliveEvery] goes out, and the notify
  /// subscription stays up. Never set outside the experiment.
  DateTime? pollPausedAt;

  /// When the last sparse keep-alive went out during the current pause (see
  /// [MultiLinkConfig.pausedKeepAliveEvery]); null until the first one. Reset
  /// by [BleService.pausePolling].
  DateTime? pausedKeepAliveAt;

  /// Notification chunks received while [pollPausedAt] was set — the
  /// "autonomous push kept flowing" half of 0103 §4 ②.
  int rxDuringPause = 0;

  /// design 0103 D5: the most recent successful keep-alive write durations
  /// (ms), newest last. Null unless [BleService.trackWriteWindow] is on, which
  /// only the multi-link controller turns on for its own links.
  List<int>? writeWindow;

  /// When this link's keep-alive last WROTE successfully — the debounce zero
  /// point for the notify-driven pacer (design 0047 Phase 1). Successful
  /// writes only, deliberately: a failing write path must not push the next
  /// attempt further away, and the timestamp of a failure says nothing about
  /// how starved the device is.
  DateTime? lastKeepAliveOkAt;

  /// FB-20 instrument: how long each SUCCESSFUL keep-alive write took.
  ///
  /// Only failures used to carry a duration, so the corpus could see the right
  /// tail (>=5 s) and nothing else — the body of the distribution was inferred
  /// from the tick quantisation instead of measured. That inference cannot tell
  /// "every write takes ~4.2 s" (a connection-parameter story) from "most take
  /// 1 s and one in five runs to 4.9 s" (a retransmission story), and the two
  /// call for different fixes. A histogram costs nine ints per link and settles
  /// it from field captures we already ask for.
  int writeOkCount = 0;
  int writeMsTotal = 0;
  int writeMsMax = 0;
  final List<int> writeMsBuckets =
      List<int>.filled(BleService.writeStatsBucketsMs.length + 1, 0);
  int writeStatsReported = 0;

  bool settingUp = false;

  /// True while Android is still bouncing through its three connect attempts,
  /// so the drops BETWEEN those attempts are not reported as a lost link.
  ///
  /// This flag used to carry a second job it was never named for — filtering
  /// the value flutter_blue_plus replays into a fresh `connectionState`
  /// subscription — and [sawConnected] has taken that job over. See
  /// [BleService.linkActionFor] for what that cost us on iOS.
  bool retryingConnect = false;

  /// Whether this link has EVER been reported connected.
  ///
  /// FB-53. A link that has never been up cannot have gone down, which is the
  /// whole of the test that tells a real drop from the `disconnected`
  /// flutter_blue_plus replays into every new subscription. Written
  /// SYNCHRONOUSLY on the `connected` event, before setup is awaited — see
  /// [BleService._onConnectionState].
  bool sawConnected = false;

  /// When [connSub] was created — the zero point for the `sub=<n>ms` field of
  /// the `conn-state:` diagnostic line.
  ///
  /// The replayed value arrives on the first microtask after `listen()`, so it
  /// lands at 0 ms; a radio event cannot. Across the corpus every one of the
  /// 906 `connecting` → `disconnected` pairs was inside 1 ms, and the number
  /// that says so has to be in the log rather than reconstructed from two
  /// timestamps by whoever reads it.
  DateTime connSubAt = DateTime.now();

  /// design 0099 P1: this link's protocol — reassembly, decode and the poll
  /// schedule — which used to be the [reassembler] / [decoder] fields the
  /// paragraphs above describe. The per-link rule they state is unchanged:
  /// one session per link, never shared.
  ///
  /// design 0099 P2: null until the GATT table has chosen a protocol (a demo
  /// link gets one at once). No session means nothing to poll and nothing to
  /// write — which is exactly what an unrecognised peripheral must get.
  ProtocolSession? session;

  /// FB-39: invalidates a connection setup that a newer connect/disconnect has
  /// superseded, so a slow unit cannot bring the app online under an identity
  /// the user has already moved away from. See [ConnectEpoch].
  final ConnectEpoch epoch = ConnectEpoch();

  /// design 0097: the simulated unit behind a DEMO link, or null for a real
  /// one. A demo link has no plugin handle ([device] stays null) and touches no
  /// platform API; the single-link getters read this alongside [device].
  ///
  /// design 0099 P3: generalised to any [SimulatedPeer], so a test can put a
  /// protocol other than RCE behind the same link machinery. [demo] is this
  /// field when it holds the demo unit.
  SimulatedPeer? peer;

  DemoPeripheral? get demo {
    final p = peer;
    return p is DemoPeripheral ? p : null;
  }

  /// Answers [demo] has scheduled and not yet delivered. Cancelled by teardown
  /// so a torn-down demo link cannot speak after it has gone.
  final Set<Timer> demoReplies = <Timer>{};
}

/// What one `connectionState` event means for the link it arrived on.
///
/// Three outcomes, and the third is the one that did not exist before FB-53:
/// an event we deliberately do nothing about. It is still WRITTEN DOWN (see
/// [BleService.diagnostics]) — an ignore that leaves no trace is
/// indistinguishable from a listener that never fired.
enum LinkAction {
  /// `connected`: run the GATT setup.
  setup,

  /// A real drop of a link that really was up.
  teardown,

  /// Nothing to do — a transitional state, or the cached value the plugin
  /// replays into a subscription that has just been created.
  ignore,
}

/// Owns the one BLE connection and exposes telemetry + control.
///
/// Single-connection model: connecting while already connected first tears the
/// previous link down. Not safe to share across isolates.
///
/// Per-link state lives in [_LinkState], keyed by device id, and [_links] holds
/// **0 or 1** entry. The keying is structural groundwork, not a capability: it
/// is what stops the singleton assumptions listed on [_LinkState] from having
/// to be found again later, one silent regression at a time.
///
/// ⚠️ THE MAP HOLDING ONE ENTRY IS NOT THE SAME AS ONE LINK BEING LIVE, and
/// this doc used to conflate them: it said "`connect()` still awaits
/// `disconnect()` first, and no caller can ask for a second concurrent link".
/// The first clause is true and the second never followed from it. What holds:
///
///   * ✅ Two `connected` events on ONE link cannot start two setups.
///     [_setupConnection] writes [_LinkState.settingUp] before its first
///     `await`, and refuses again once `_state` is [BleLinkState.ready].
///   * ✅ A `connect()` awaited to completion before the next one leaves one
///     link: the second call's `disconnect()` tears the first down.
///   * ✅ Two `connect()` calls for the same id, the second arriving while the
///     first is still inside its opening `await disconnect()`, ALSO leave one
///     live link — since 2026-08-14. They still both get past `disconnect()`
///     (which only ever looks at [_current], and only clears the handle AFTER
///     the platform answers); what changed is what happens to the link the
///     later call displaces. See [_dropAllLinks] and [_installLink].
///
/// THE DEFECT THAT FIXED, kept because the shape of it is the reason the map
/// is written in exactly one place now. The third case used to leave TWO live
/// links: `connect()` opened with a bare `_links.clear()`, and that line
/// dropped the earlier entry without cancelling the `connectionState` and
/// notify subscriptions it owned. The orphan kept its own reassembler,
/// decoder, keep-alive timer, tick counter and write histogram, and nothing
/// above the transport could see it, because every single-connection getter
/// here reports the one link in [_links].
///
/// The window was as long as a platform disconnect takes, not a scheduling
/// hair: a field capture (batch 2026.08.13/001) holds two connect requests
/// 1.9 s apart followed by eighteen minutes in which one connection ran two
/// GATT setups, wrote every inbound chunk to the log twice, fed two decoders
/// into one telemetry stream (CSV `samples` 2.48x that unit's own baseline)
/// and closed with two keep-alive write histograms carrying different totals.
///
/// The invariant that replaces the claim, and the one to hold this class to:
/// **a link that is not in [_links] has been torn down.** It is stated as one
/// rule rather than a fix to one line because the line was never the point —
/// any other way out of the map would have had the same consequence.
/// `test/double_gatt_setup_test.dart` pins both halves: the guards that always
/// held, and the reproduction, which now asserts the remedy.
class BleService {
  BleService({
    CommandBuilder commands = const CommandBuilder(),
    MetadataParser parser = const NoopMetadataParser(),
    List<DeviceProfile>? profiles,
  }) {
    _commands = commands;
    _parser = parser;
    // design 0099 P2: the protocols a link may turn out to speak. RCE is the
    // default so every existing construction — including the test doubles
    // that `extends BleService` — keeps behaving exactly as before.
    _profiles = List<DeviceProfile>.unmodifiable(
        profiles ?? [RceProfile(parser: parser, commands: commands)]);
    // One persistent listener turns plugin scan results into [DiscoveredDevice].
    _scanSub = FlutterBluePlus.scanResults.listen(_onScanResults);
  }

  late final CommandBuilder _commands;

  /// Device-metadata parser handed to every link's decoder (stateless; the open
  /// build's is a no-op). Held rather than pre-applied because a decoder is now
  /// built per link instead of once per service.
  late final MetadataParser _parser;

  /// Every protocol this service can speak, in priority order (design 0099).
  late final List<DeviceProfile> _profiles;

  /// The session a DEMO link speaks. A demo unit is an RCE unit by
  /// construction, so it skips the GATT match (design 0099 §3.4, last line).
  ProtocolSession _demoSession() =>
      RceSession(parser: _parser, commands: _commands);

  /// Live links by device id. **0 or 1 entry today** (see the class doc).
  ///
  /// An entry OUTLIVES its teardown, and that is deliberate: `disconnect()` has
  /// to be able to invalidate a setup that is mid-await even after the plugin
  /// handle was cleared — precisely the window the FB-39 guard exists for. The
  /// entry is dropped by the next `connect()` or by `dispose()`.
  ///
  /// ⚠️ "Torn down" and "dropped" are different things, and the implication
  /// runs ONE way: torn down but still in the map is the normal resting state
  /// (previous paragraph), while **dropped without being torn down is the fault
  /// this class was carrying** — a `_LinkState` still holding live
  /// subscriptions, a keep-alive timer and its own decoder, with nothing left
  /// pointing at it. So this map is written in exactly two places, and one of
  /// them calls the other: [_dropAllLinks] (removal, tears down what it
  /// removes) and [_installLink] (insertion, via [_dropAllLinks]). Anything
  /// that reaches for `_links.clear()` or `_links[x] = y` again re-opens it.
  final Map<String, _LinkState> _links = <String, _LinkState>{};

  /// The link the single-connection getters report on. Survives teardown for
  /// the same reason the decoder used to: `currentSample` must keep returning
  /// the last values after a drop, not go blank.
  _LinkState? _current;

  /// The unit the phone was asked to bring back by itself ([connect] with
  /// `autoConnect`), until that is taken back.
  ///
  /// The plugin remembers such a unit until `disconnect()` is called on it, not
  /// until it is connected. It asks the phone again after every drop, and each
  /// time the radio comes on, also when the request itself was refused. So it
  /// can outlive the link it was made for, and by then no handle is left here
  /// to call `disconnect()` on.
  String? _autoConnectId;

  /// Every unit this process has asked the phone to connect, on whichever
  /// [BleService]: multi-link has one of its own for each unit.
  static final Set<String> _askedFor = <String>{};

  /// How many times this service has been asked for a [connect] or a
  /// [disconnect]. A connect that is not the last of them any more gives way.
  int _asks = 0;

  /// Reported by [currentSample] before any link has ever existed. Held rather
  /// than built per call so repeated reads keep returning the same instance,
  /// as a service-lifetime decoder used to.
  final TelemetrySample _noTelemetry = TelemetrySample.empty();

  StreamSubscription<List<ScanResult>>? _scanSub;

  /// Human-readable reason for the most recent disconnect (flutter_blue_plus
  /// [DisconnectReason]: code + description), or null if none/unknown. Surfaced
  /// so the controller can log WHY a link dropped (supervision timeout vs a
  /// peripheral-initiated close), which is what on-device disconnect debugging
  /// needs. Cross-platform.
  String? _lastDisconnect;

  /// The most recent disconnect reason (see [_lastDisconnect]).
  String? get lastDisconnect => _lastDisconnect;

  /// Execution-gap instrument (design 0047 Phase 0). Ticked by the keep-alive
  /// callback, asked on every inbound BLE event; its line goes out on
  /// [diagnostics] because the captures that need it are exactly the ones that
  /// arrive with the raw-packet log off. Service-level, not per-link: it
  /// measures the isolate, and the isolate is shared. Reset at teardown so
  /// idle time between links is never reported as a gap.
  final ExecGapTracker _execGap = ExecGapTracker();

  /// Ask [_execGap] about one inbound event and publish its line, if any.
  void _checkExecGap(String endedBy) {
    final line = _execGap.onEvent(endedBy, DateTime.now());
    if (line != null) _diagnostics.emitIfOpen(line);
  }

  /// Notify-driven keep-alive pacing (design 0047 Phase 1). Service-level like
  /// [_execGap] and for the same reason: it describes the isolate's execution
  /// regime (backgrounded on iOS), not any one link. Inactive by default and
  /// on every platform whose monitor strategy does not opt in — Android's
  /// keep-alive stays timer-driven under the foreground service, unchanged.
  final NotifyKeepAlivePacer _pacer = NotifyKeepAlivePacer();

  /// Switch the keep-alive between timer-driven (default, foreground) and
  /// notify-driven (iOS background window). Idempotent; the closing summary
  /// line goes to [diagnostics] like every other transport instrument.
  ///
  /// The ONLY caller is `ConnectionController`, gated on
  /// `MonitorService.pacesKeepAliveInBackground` — which is how "Android never
  /// takes this path" is enforced structurally rather than by a platform check
  /// buried here.
  void setNotifyDrivenKeepAlive(bool active) {
    final line = _pacer.setActive(active, DateTime.now());
    if (line != null) _diagnostics.emitIfOpen(line);
  }

  /// Whether keep-alives currently ride the notify path. Test-visible so the
  /// platform dispatch can be asserted directly.
  @visibleForTesting
  bool get notifyDrivenKeepAlive => _pacer.active;

  /// Keep-alive cadence (~1 Hz). The battery streams telemetry as long as it
  /// keeps receiving a poll token; exact cadence is not protocol-critical.
  static const Duration keepAliveInterval = Duration(seconds: 1);

  /// Upper edges (ms) of the keep-alive write-duration histogram; a final
  /// open-ended bucket catches everything at or past the last edge. Chosen to
  /// straddle [keepAliveWriteTimeout]: the question FB-20 leaves open is where
  /// the body of the distribution sits, not how far the tail goes.
  static const List<int> writeStatsBucketsMs = [
    100, 250, 500, 1000, 2000, 3000, 4000, 5000
  ];

  /// Emit the histogram every N successful writes. 60 is about a minute on a
  /// healthy link and about five minutes on the slowest unit measured, so the
  /// line is rare enough not to crowd the packet log it shares.
  static const int writeStatsEvery = 60;

  /// Write timeout for a keep-alive poke.
  ///
  /// flutter_blue_plus defaults to 15 s, which is 15 poll periods — a stalled
  /// write sat there long past the point the tick was useful, and the error
  /// only surfaced once the app resumed. A few periods is enough to tell
  /// "this write is not coming back" without being trigger-happy.
  static const Duration keepAliveWriteTimeout = Duration(seconds: 5);

  /// No inbound frame for this long, while the link still reports ready, means
  /// telemetry has stalled — the readouts on screen are stale even though the
  /// connection looks healthy. Observed cause: Android suspending the app
  /// (screen off / background), where RX and TX stop together for minutes and
  /// then flush a backlog. Deliberately several poll periods so a momentary gap
  /// does not flap the indicator.
  static const Duration telemetryStallThreshold = Duration(seconds: 8);

  /// Pure keep-alive scheduler (PROTOCOL.md §2). Selects which poll token to
  /// write for a given 1-based [tick] and whether the connected unit is a power
  /// bank (device-type 0x22, from decoded telemetry). Extracted as a static pure
  /// function so the schedule is unit-testable without a live connection.
  ///
  /// Order (per PROTOCOL.md §2 — the metadata poll is checked BEFORE the
  /// power-bank extended poll, so a tick that is both %25 and %5 sends `@`):
  ///   * tick == 1          -> `!#` (0x21 0x23) — every device, once.
  ///   * %25 == 0            -> `@`  (0x40) — slow metadata (all devices).
  ///   * power bank & %5==0  -> `!#` — continuous SOC / port refresh.
  ///   * otherwise           -> `#`  (0x23).
  ///
  /// design 0099 P1: the schedule itself now lives in [rceTokenFor], which is
  /// what [RceSession.nextPoll] calls. This static stays so the tests that pin
  /// the schedule through it keep doing so unchanged.
  static List<int> keepAliveTokenFor(
    CommandBuilder commands, {
    required int tick,
    required bool isPowerBank,
  }) =>
      rceTokenFor(commands, tick: tick, isPowerBank: isPowerBank);

  /// Per-platform connect tuning (D.4). Android's `connectGatt` fails fast on a
  /// stale handle and frequently bounces on the FIRST attempt, so a few retries
  /// at a generous timeout are appropriate. iOS's `connectPeripheral` has NO
  /// native timeout (it waits forever) and a stale/uncached NSUUID never
  /// resolves, so we use a SINGLE attempt at a SHORT timeout — that way a stale
  /// saved id surfaces an error in seconds instead of 3×20s = 60s of frozen
  /// spinner. Both are pure functions of the platform for unit-testing.
  static const Duration androidConnectTimeout = Duration(seconds: 20);
  static const Duration iosConnectTimeout = Duration(seconds: 8);

  /// Number of connect attempts to make on [isIOS]. iOS = 1 (no native
  /// timeout, retrying only multiplies the freeze); Android = 3 (connect-bounce
  /// recovery).
  static int connectAttemptsFor({required bool isIOS}) => isIOS ? 1 : 3;

  /// What to do with a `connectionState` event, given what the link has seen.
  /// Pure and static for the same reason [connectAttemptsFor] and
  /// `reconnectBackoff` are: the policy is the thing worth testing, and a
  /// decision table that needs a radio to exercise is a decision table nobody
  /// checks.
  ///
  /// FB-53. What this replaces was one line — `if (link.retryingConnect)
  /// return;` — doing two jobs under one name. [_LinkState.retryingConnect]
  /// means "Android is mid-bounce, do not report the bounces". It was ALSO the
  /// only filter on the value flutter_blue_plus replays into a brand-new
  /// `connectionState` subscription: 1.36.8 builds that stream with
  /// `newStreamWithInitialValue` over a cache it only ever writes
  /// (`bluetooth_device.dart:334-348`, `flutter_blue_plus.dart:447`), so the
  /// first thing every subscriber receives — on the first microtask after
  /// `listen()`, before `device.connect()` has even taken the plugin's global
  /// mutex — is the cached state, which on a cold connect is `disconnected`.
  ///
  /// On Android `connectAttemptsFor` is 3, the flag is true, and the replayed
  /// value was swallowed. On iOS it is 1, the flag is false, and the replayed
  /// value was read as a real drop that tore down the connection still being
  /// built — every single connect, one millisecond in. The corpus holds 906
  /// `link: connecting` → `link: disconnected` pairs, 906 of them inside 1 ms;
  /// `2026.08.03/004` contributes 53 of them, plus a cold start where the user
  /// waited 15.3 s for a device sitting on the desk while three phantom drops
  /// each burned a rung of the backoff ladder.
  ///
  /// [sawConnected] is the fact `retryingConnect` was standing in for, and it
  /// says the same thing on both platforms — which is the point. Android's
  /// behaviour was only ever correct by the accident of `attempts == 3`; state
  /// the invariant instead of relying on a constant to keep implying it.
  static LinkAction linkActionFor(
    BluetoothConnectionState s, {
    required bool sawConnected,
    required bool retryingConnect,
  }) {
    if (s == BluetoothConnectionState.connected) return LinkAction.setup;
    if (s != BluetoothConnectionState.disconnected) return LinkAction.ignore;
    // Android's retry window still wins on its own terms: mid-bounce drops are
    // this method's caller's business only after the loop gives up.
    if (retryingConnect) return LinkAction.ignore;
    return sawConnected ? LinkAction.teardown : LinkAction.ignore;
  }

  /// Our own service-discovery timeout — deliberately SHORTER than the 15 s
  /// flutter_blue_plus applies internally.
  ///
  /// The point is to be the one who notices. With no timeout of our own, the
  /// plugin's fires first and arrives as an exception out of a stream listener,
  /// which is why a field capture holds 101 `Uncaught:` lines. Owning the
  /// timeout lets us retry once and write a readable line instead.
  ///
  /// 8 s is now MEASURED, not guessed. It used to say "an ESTIMATE, not a
  /// measured optimum ... revisit once enough field captures exist"; they do.
  ///
  /// Every successful discovery leaves `link: connected` → `GATT dump:` in the
  /// capture log, and that interval IS the discovery time. 168 of them across
  /// the corpus, deduplicated by absolute timestamp because a rolling log
  /// re-exports the same event under several batch numbers. The 89 from
  /// `<=0.6.12` are the ones worth quoting: this timeout did not exist yet, so
  /// they are NOT censored at 8 s.
  ///
  ///     p50 1.26 s | p90 4.83 s | p95 6.21 s
  ///     <=2 s 74.2% | <=5 s 91.0% | <=8 s 96.6% | <=12 s 98.9% | <=15 s 98.9%
  ///
  /// So raising it buys almost nothing: 8 -> 10 s recovers 0.00 pp (no
  /// successful discovery ever landed between 8 and 10 s), 8 -> 12 s recovers
  /// 2.25 pp for four extra seconds on every attempt that is going to fail
  /// anyway. Only three samples exceeded 8 s (10.08, 10.99, 21.03 s) and the
  /// last is not real — it outruns the plugin's own 15 s, so it can only be an
  /// iOS-backgrounded capture whose Dart timers were frozen.
  ///
  /// ⚠️ Read that as "8 s is not the problem", NOT as "discovery is reliable".
  /// `2026.08.03/003` holds thirteen consecutive connections on one phone where
  /// discovery never answered at all — 26 attempts, 0 successes, healed only by
  /// restarting the app. A threshold cannot fix a call that never returns; see
  /// `docs/feedback-analysis/2026.08.03-003.md`.
  ///
  /// The other constraint is unchanged and still binding: it has to be under
  /// the plugin's 15 s or it never fires, and the plugin's arrives as an
  /// exception out of a stream listener — which is why one field capture holds
  /// 101 `Uncaught:` lines.
  static const Duration discoverTimeout = Duration(seconds: 8);

  /// Service-discovery attempts. **One** — FB-51, design 0031 §4.2.
  ///
  /// It was two, on the reasoning that a capture had shown discovery failing and
  /// then succeeding, so one shot throws away a link that was about to work.
  /// That reasoning was measured and did not survive: the second attempt cannot
  /// do what it claims. [withTimeoutRetry] abandons the first call without
  /// CANCELLING it, and `discoverServices` holds flutter_blue_plus's `"global"`
  /// FIFO mutex — one lock for every GATT operation on every device, not one per
  /// device — until its own 15 s expires. So attempt 2 spends its whole 8 s
  /// queued in `mtx.take()` and never reaches the platform at all.
  ///
  /// The field logs show precisely that shape. In `2026.08.03/003` attempt 2
  /// failed 8.001–8.002 s after attempt 1 in eleven of twelve rounds, with no
  /// variance worth the name — the signature of a wait on a lock, not of a radio
  /// being asked anything. Across the corpus a second attempt rescued 5 setups
  /// against 51 that failed anyway.
  ///
  /// So the retry is now the RECONNECT, not a second call on a link whose
  /// discovery is already wedged: one attempt, then [_setupConnection] drops the
  /// link for real (see the `catch` there) and the controller's backoff decides
  /// whether to come back. That also halves the round — 8 s instead of 16 s.
  ///
  /// ⚠️ Do not put this back to 2 without reading design 0031 §4.2. The other
  /// half of the fix — giving the plugin the deadline via
  /// `discoverServices(timeout:)`, so its own `finally` releases the mutex — is
  /// deliberately NOT done yet: it moves the CCCD path that FB-45 shares, and it
  /// changes the exception type the whole corpus greps for.
  static int discoverAttemptsFor({required bool isIOS}) => 1;

  /// How long to wait for the "you are disconnected" confirmation when tearing
  /// down a link whose GATT setup just failed.
  ///
  /// flutter_blue_plus defaults to 35 s. On a failure path that is nonsense:
  /// nothing downstream needs the confirmation, and the user is already looking
  /// at a spinner. 5 s is the number this app already uses for "a BLE operation
  /// that has not come back is not coming back" ([keepAliveWriteTimeout]);
  /// reusing that judgement beats minting a second one.
  static const Duration setupFailureDisconnectTimeout = Duration(seconds: 5);

  /// Our own CCCD-enable timeout — again SHORTER than the plugin's 15 s.
  ///
  /// FB-45. `b64c5b5` (v0.6.13) gave service discovery a timeout and a retry
  /// and left the line under it bare, so `setNotifyValue(true)` still inherited
  /// the plugin's 15 s. Two field captures show the same shape to the tenth of
  /// a second — `2026.07.31/005` session 66 on 0.6.12 and `2026.08.01/007`
  /// session 14 on 0.6.13: connected, GATT dump fine, frames ALREADY arriving
  /// (the peripheral was still notifying from the previous subscription), then
  /// exactly 15.0 s later the CCCD write gives up and the link is dropped.
  /// `ready` is never published, so the dashboard stays empty while history
  /// keeps filling — the user's words were "history shows connected, the main
  /// screen never comes up".
  ///
  /// 5 s, because this is a WRITE and not a discovery. Enabling notifications
  /// is one two-byte CCCD write — an ATT round trip on the order of a
  /// connection interval — whereas discovery walks the whole GATT table. The
  /// app already has a considered number for "a write that has not come back is
  /// not coming back": [keepAliveWriteTimeout], 5 s, several poll periods.
  /// Reusing that judgement is better than minting a second one.
  ///
  /// ⚠️ Like [discoverTimeout] this is an ESTIMATE, not a measured optimum. No
  /// capture holds a CCCD enable that was slow and then SUCCEEDED, so there is
  /// no distribution to fit — only the failures (15.0 s, twice) and two hard
  /// constraints: it must be under the plugin's 15 s or it never fires, and
  /// [notifyAttempts] × this must keep the whole setup budget under what it
  /// replaces. Revisit once a field capture can measure a successful one.
  static const Duration notifyTimeout = Duration(seconds: 5);

  /// CCCD-enable attempts. Two, for the same reason discovery gets two: the
  /// captures show a link that is otherwise healthy — services discovered,
  /// notifications flowing — thrown away on a single stuck write. 2 × 5 s is
  /// still a THIRD less wall clock than the single 15 s it replaces.
  static const int notifyAttempts = 2;

  /// Connect timeout to use on [isIOS].
  static Duration connectTimeoutFor({required bool isIOS}) =>
      isIOS ? iosConnectTimeout : androidConnectTimeout;

  /// Run [action] under [timeout], retrying up to [attempts] times, reporting
  /// each failure through [onFailure] and rethrowing the last one if none
  /// succeed.
  ///
  /// Extracted so the two GATT-setup steps share ONE policy rather than two
  /// copies that can drift, and so the policy itself is testable without a live
  /// peripheral — which is the whole reason FB-45 survived FB-23's fix: the
  /// retry lived inside `_discoverServices` and could not be applied to
  /// anything else without being written out again.
  ///
  /// Every failure is logged, including the ones a later attempt recovers from:
  /// a capture where setup fails once and then succeeds looks identical to one
  /// that succeeded first time unless the failures are written down.
  static Future<T> withTimeoutRetry<T>(
    Future<T> Function() action, {
    required Duration timeout,
    required int attempts,
    required void Function(int attempt, int of, Object error) onFailure,
  }) async {
    Object? lastErr;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        return await action().timeout(timeout);
      } catch (e) {
        lastErr = e;
        onFailure(attempt, attempts, e);
      }
    }
    throw lastErr!;
  }

  // ---- outbound streams ----
  final StreamController<TelemetrySample> _telemetry =
      StreamController<TelemetrySample>.broadcast();
  final StreamController<DeviceMetadata> _deviceMetadata =
      StreamController<DeviceMetadata>.broadcast();
  final StreamController<BleLinkState> _link =
      StreamController<BleLinkState>.broadcast();
  final StreamController<List<DiscoveredDevice>> _scan =
      StreamController<List<DiscoveredDevice>>.broadcast();
  final StreamController<BlePacketEvent> _packets =
      StreamController<BlePacketEvent>.broadcast();
  final StreamController<String> _diagnostics =
      StreamController<String>.broadcast();

  BleLinkState _state = BleLinkState.disconnected;
  final Map<String, DiscoveredDevice> _scanSeen = {};

  /// Decoded telemetry snapshots — one per inbound register update.
  Stream<TelemetrySample> get telemetry => _telemetry.stream;

  /// Device-metadata snapshots. On the open build the
  /// injected parser is [NoopMetadataParser], so this stream never emits and the
  /// value stays [EmptyDeviceMetadata]. A closed build injects a real parser.
  Stream<DeviceMetadata> get deviceMetadata => _deviceMetadata.stream;

  /// Connection lifecycle.
  Stream<BleLinkState> get linkState => _link.stream;

  /// Deduplicated scan results (filtered on the vendor service).
  Stream<List<DiscoveredDevice>> get scanResults => _scan.stream;

  /// Raw TX/RX wire events for the diagnostics packet log (DEFAULT OFF — the
  /// controller decides whether to subscribe/persist).
  Stream<BlePacketEvent> get packets => _packets.stream;

  /// One-line transport diagnostics for the ALWAYS-ON event log.
  ///
  /// FB-53. Deliberately not [packets]: that stream is the raw-packet log,
  /// which is off by default, and the captures that most need explaining are
  /// exactly the ones that arrive with it off. The controller forwards this
  /// straight onto its event path, the same one `link: ready` uses — the
  /// precedent is `_logUnrecognisedDeviceType`, for the same reason.
  ///
  /// Volume is a few lines per connection, not per frame.
  Stream<String> get diagnostics => _diagnostics.stream;

  /// Adapter (radio) on/off/unauthorized state.
  Stream<BluetoothAdapterState> get adapterState =>
      FlutterBluePlus.adapterState;

  /// Opt into CoreBluetooth state restoration (design 0060 §3.8 / FB-67).
  ///
  /// 🔴 CALL SITE IS LOAD-BEARING, and there is exactly one that works:
  /// `bootstrap()`, after `WidgetsFlutterBinding.ensureInitialized()` and
  /// BEFORE `AppServices.create`. The plugin passes
  /// `CBCentralManagerOptionRestoreIdentifierKey` only at the moment it
  /// CONSTRUCTS the `CBCentralManager`, behind a one-shot
  /// `if (self.centralManager == nil)` guard, and it constructs it lazily on the
  /// first platform call that is not `setLogLevel`/`setOptions`. Ours is
  /// `ConnectionController`'s constructor subscribing to [adapterState], which
  /// makes `getAdapterState` — so anything after that point is silently a no-op.
  /// It is also why this must NOT move into `AppServices.create`: 37 test suites
  /// build one, and none of them have a platform to answer.
  ///
  /// That laziness is also what makes restoration work at all after a background
  /// wake: `willRestoreState:` cannot be delivered until the manager exists, and
  /// the plugin hooks nothing into app launch — so Dart must touch FBP on every
  /// launch. It already does, on the same line as above.
  ///
  /// BOTH named arguments are passed explicitly. They both default, so passing
  /// one resets the other; `showPowerAlert: true` is the plugin's own default
  /// and is written out so "we did not change that one" is visible in source
  /// rather than inferred from an absence.
  ///
  /// Android is unaffected — the plugin documents the option as iOS/macOS only —
  /// so there is deliberately no platform branch to keep in step.
  static Future<void> enableStateRestoration() =>
      FlutterBluePlus.setOptions(showPowerAlert: true, restoreState: true);

  /// Current link state (latest value of [linkState]).
  BleLinkState get currentState => _state;

  /// Latest accumulated telemetry snapshot (folds prior frames).
  TelemetrySample get currentSample =>
      _current?.session?.sample ?? _noTelemetry;

  /// Latest accumulated engineering metadata (opaque; empty on the open build).
  DeviceMetadata get currentDeviceInfo =>
      _current?.session?.metadata ?? const EmptyDeviceMetadata();

  /// Remote id of the connected/connecting device, or null.
  String? get connectedDeviceId =>
      _current?.device?.remoteId.str ??
      (_current?.peer != null ? _current?.deviceId : null);

  /// Advertised name of the connected device (e.g. "RCE-SCAP_II"), or ''.
  String get connectedDeviceName =>
      _current?.device?.platformName ?? _current?.demo?.kind.advertisedName ?? '';

  /// True while the current link is a demo one (design 0097).
  bool get isDemoLink => _current?.demo != null;

  /// True while a scan is in progress.
  bool get isScanning => FlutterBluePlus.isScanningNow;

  /// Live scanning flag stream.
  Stream<bool> get scanning => FlutterBluePlus.isScanning;

  // ---------------------------------------------------------------------------
  // Permissions / adapter
  // ---------------------------------------------------------------------------

  /// The runtime permissions BLE scanning needs on Android API [sdkInt].
  ///
  /// Location ONLY on API <= 30, where the platform gates BLE scanning on it.
  /// On API 31+ BLUETOOTH_SCAN is declared `neverForLocation` in the manifest,
  /// so scanning needs no location at all — and asking for it anyway put a
  /// location prompt on the scan tab for every Android 12+ user (demo mode
  /// included), contradicting the privacy policy's "location is requested
  /// only when you turn on speed detection" and handing Play review an
  /// unexplained sensitive permission (design 0102). flutter_blue_plus draws
  /// the same line in its own startScan (FlutterBluePlusPlugin.java, `SDK_INT
  /// >= 31` vs `<= 30`, with androidUsesFineLocation left at its false default).
  ///
  /// [sdkInt] null = unknown (channel failed): keep location, i.e. the old
  /// behaviour, because a missing location grant on API <= 30 means a scan
  /// that silently finds nothing.
  @visibleForTesting
  static List<Permission> blePermissionsFor(int? sdkInt) => [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        if (sdkInt == null || sdkInt <= 30) Permission.locationWhenInUse,
      ];

  static Future<int?> _androidSdkInt() async {
    // Bounded: this is a plain channel call with no user in the loop, so a
    // reply that never comes must not be able to park every scan behind it
    // (2026-11-14 ROG Phone 9 Pro report: a tap on 重新掃描 reached no plugin
    // at all). Null falls back to the conservative permission list.
    try {
      return await const MethodChannel('com.winepaster.openSmartBatt/monitor')
          .invokeMethod<int>('sdkInt')
          .timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('OSB scan: sdkInt failed: $e');
      return null;
    }
  }

  /// Requests the runtime permissions BLE needs. On Android 12+ the critical
  /// pair is BLUETOOTH_SCAN + BLUETOOTH_CONNECT; pre-12 devices fall back to
  /// location for scanning. Returns true when scanning + connecting are allowed.
  Future<bool> ensurePermissions() async {
    if (!Platform.isAndroid) return true; // iOS prompts on first BLE use.

    // Every step is traced to logcat (`debugPrint` survives release builds):
    // this is the one stretch of the scan path that reaches no BLE plugin, so
    // a stall here used to be indistinguishable from a tap that never landed.
    // Deliberately NO timeout on `request()` — on a first launch it waits on
    // the system dialog, i.e. on the user, for as long as they take.
    final sdkInt = await _androidSdkInt();
    final wanted = blePermissionsFor(sdkInt);
    debugPrint('OSB scan: permissions sdkInt=$sdkInt request=$wanted');
    final statuses = await wanted.request();
    debugPrint('OSB scan: permissions result=$statuses');

    final scanOk = statuses[Permission.bluetoothScan]?.isGranted ?? false;
    final connectOk =
        statuses[Permission.bluetoothConnect]?.isGranted ?? false;
    final locationOk =
        statuses[Permission.locationWhenInUse]?.isGranted ?? false;

    // On Android 12+, bluetoothScan/Connect are the source of truth. On <12 the
    // plugin reports those as granted and gates scanning on location instead.
    return (scanOk && connectOk) || locationOk;
  }

  /// Request POST_NOTIFICATIONS (Android 13+) for the ongoing notification of
  /// the Android foreground service — the thing that stops the OS freezing this
  /// process (and with it the 1 Hz keep-alive) once the screen goes off.
  ///
  /// Deliberately returns void and never throws: the caller must not gate the
  /// foreground service on the outcome. Denying it hides the notification but
  /// leaves monitoring — and the BLE link — running.
  Future<void> ensureNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await Permission.notification.request();
    } catch (_) {
      // No plugin channel (tests) or an OEM that rejects the request.
    }
  }

  /// True if the Bluetooth adapter is currently on.
  Future<bool> isAdapterOn() async {
    if (await FlutterBluePlus.isSupported == false) return false;
    return FlutterBluePlus.adapterStateNow == BluetoothAdapterState.on;
  }

  // ---------------------------------------------------------------------------
  // Scanning
  // ---------------------------------------------------------------------------

  /// Start scanning. We deliberately do NOT pass `withServices`: many devices
  /// (incl. this hardware) do not advertise their 128-bit service UUID in the
  /// advertisement packet, so an OS-level service filter would hide them. We
  /// scan everything and filter in [_onScanResults] (keep named devices and any
  /// that DO advertise the vendor service). Results arrive on [scanResults].
  Future<void> startScan(
      {Duration timeout = const Duration(seconds: 15)}) async {
    if (FlutterBluePlus.isScanningNow) {
      debugPrint('OSB scan: ble.startScan skipped — plugin already scanning');
      return;
    }
    // D.1: on iOS the CBCentralManager transitions `.unknown` → `.poweredOn`
    // asynchronously (a few hundred ms after first init, and only once the
    // permission dialog is resolved). Calling startScan before the adapter is
    // on throws the platform's PlatformException — so wait (bounded) for `on`
    // first.
    await _awaitAdapterOn(const Duration(seconds: 6));
    debugPrint('OSB scan: adapter=${FlutterBluePlus.adapterStateNow}, '
        'calling FlutterBluePlus.startScan');
    _scanSeen.clear();
    _scan.emitIfOpen(const <DiscoveredDevice>[]);
    // D.1: do NOT swallow the "Bluetooth must be turned on" / unauthorized
    // failure — let it propagate so the controller can surface a real UI error
    // (and distinguish off vs unauthorized via the adapter state).
    await FlutterBluePlus.startScan(
      timeout: timeout,
      androidScanMode: AndroidScanMode.lowLatency,
    );
  }

  /// Wait until the Bluetooth adapter reports `on`, bounded by [timeout]. On
  /// timeout we fall through (the subsequent startScan will throw the
  /// exception the caller surfaces).
  Future<void> _awaitAdapterOn(Duration timeout) async {
    if (FlutterBluePlus.adapterStateNow == BluetoothAdapterState.on) return;
    try {
      await FlutterBluePlus.adapterState
          .where((s) => s == BluetoothAdapterState.on)
          .first
          .timeout(timeout);
    } on TimeoutException {
      // Fall through — startScan will throw and the controller reports it.
    }
  }

  /// Deep-link to the OS app-settings page (D.2): used when Bluetooth
  /// permission is `unauthorized` so the user can grant it. Returns true if the
  /// settings page was opened.
  Future<bool> openBluetoothSettings() => openAppSettings();

  /// Stop an in-progress scan.
  Future<void> stopScan() async {
    if (FlutterBluePlus.isScanningNow) {
      await FlutterBluePlus.stopScan();
    }
  }

  void _onScanResults(List<ScanResult> results) {
    var changed = false;
    for (final r in results) {
      final id = r.device.remoteId.str;
      final name = r.device.platformName.isNotEmpty
          ? r.device.platformName
          : r.advertisementData.advName;
      // Vendor if any protocol we speak recognises it — for RCE, the vendor
      // service UUID (most precise) OR a vendor name token; see
      // [looksLikeVendorName] for why that is a token-prefix match. Soft
      // evidence only: it orders the list, it never picks the protocol
      // (design 0099 §3.4).
      final ad = AdvertisementEvidence(name: name, serviceUuids: [
        for (final g in r.advertisementData.serviceUuids) normaliseUuid(g.str128)
      ]);
      final isVendor = _profiles.any((p) => p.looksLikeThisDevice(ad));
      final existing = _scanSeen[id];
      if (existing == null ||
          existing.rssi != r.rssi ||
          existing.name != name ||
          existing.isVendor != isVendor) {
        _scanSeen[id] = DiscoveredDevice(
          id: id,
          name: name,
          rssi: r.rssi,
          isVendor: isVendor,
        );
        changed = true;
      }
    }
    if (changed) {
      // RCE (vendor) devices first, then by signal strength.
      final list = _scanSeen.values.toList()
        ..sort((a, b) {
          if (a.isVendor != b.isVendor) return a.isVendor ? -1 : 1;
          return b.rssi.compareTo(a.rssi);
        });
      _scan.emitIfOpen(list);
    }
  }

  // ---------------------------------------------------------------------------
  // Connection
  // ---------------------------------------------------------------------------

  /// Connect to [deviceId], discover the GATT characteristics, enable notify,
  /// and begin streaming telemetry + keep-alives. Tears down any prior link
  /// first. Emits [BleLinkState] transitions on [linkState].
  ///
  /// The last request wins. A connect that is overtaken by another one, or by a
  /// [disconnect], before it has got to its unit returns without having touched
  /// it. That is no failure, and it leaves the state to whoever overtook it.
  Future<void> connect(String deviceId,
      {Duration? timeout, bool autoConnect = false}) async {
    // FB-39: open a new epoch BEFORE anything else, so a setup already awaiting
    // for the previous device abandons itself instead of publishing `ready`
    // over the top of this one. `disconnect()` opens another; both invalidate
    // the same older work, and opening twice is harmless.
    //
    // Per-link now, so the sweep is over every link that exists. With one link
    // that is the same single bump it always was; with several it is still the
    // right rule for THIS call, because a manual connect is a request to be on
    // one unit — it is `disconnect()` below, not the epoch, that decides how
    // many links survive.
    _invalidateAllLinks();
    final ask = ++_asks;
    await _leaveCurrent(next: deviceId);
    await stopScan();
    // 2026-12-25: this used to go on whatever had been asked for meanwhile, and
    // the two awaits above take as long as the phone needs to let go of the
    // unit before. Two units tapped one after the other were then both asked
    // for. The first link was replaced here without the phone being told
    // ([_installLink]), so the phone held a unit that the app called not
    // connected until the app was closed.
    if (ask != _asks) return;
    _askedFor.add(deviceId);

    // design 0097: a demo id never reaches the plugin. Branching here, after
    // the shared teardown above, keeps "connecting replaces the previous link"
    // one rule for both kinds.
    final demoKind = DemoKind.fromId(deviceId);
    if (demoKind != null) return _connectDemo(deviceId, demoKind);

    final device = BluetoothDevice.fromId(deviceId);
    final link = _LinkState(deviceId: deviceId, device: device);

    // A fresh connect starts from a clean slate. Dropping the entries is what
    // the old `_reassembler.reset(); _decoder.reset(); _settingUp = false;`
    // did — a new [_LinkState] simply cannot carry the previous unit's buffer,
    // accumulated sample or half-finished setup into this one.
    //
    // This line used to read `_links.clear()`, and the `await disconnect()`
    // above was trusted to have already torn down whatever it dropped. It had
    // not, whenever a second `connect()` overtook the first inside that await:
    // the entry vanished and its owner kept streaming. [_installLink] makes
    // the two inseparable.
    //
    // ⚠️ NOTHING BETWEEN HERE AND THE `listen()` BELOW MAY `await`. The
    // displacement and this link's own subscription have to land in one
    // synchronous frame, or a concurrent `connect()` fits between them and we
    // are back to a live link nobody can reach. See [_dropAllLinks].
    _installLink(link);
    _current = link;
    _setState(BleLinkState.connecting);

    // Stamp the subscription's own zero point BEFORE creating it: the first
    // value it delivers arrives one microtask later, and `sub=0ms` in the
    // `conn-state:` line is what identifies it as the plugin's replayed cache
    // value rather than anything the radio said.
    link.connSubAt = DateTime.now();
    link.connSub =
        device.connectionState.listen((s) => _onConnectionState(link, s));

    // 2026-12-24 review: the attempt below can outlive its own link. A newer
    // [connect] — or a [disconnect] — opens a new epoch on this link (and a
    // connect also displaces it from [_links]) while `device.connect` is still
    // awaiting the plugin, and nothing here used to notice. Android's loop then
    // went on to attempts 2 and 3 against the abandoned unit, each one taking
    // flutter_blue_plus's FIFO `"global"` mutex for up to 20 s AHEAD of the new
    // unit's service discovery, and its final failure ran
    // `_teardown(emitDisconnected: true)` — a `disconnected` broadcast that the
    // controller read as the NEW unit's session ending. So: captured here,
    // after [_installLink] and before the first await, and asked before every
    // further attempt and before any failure handling.
    final epoch = link.epoch.current;
    bool superseded() =>
        !link.epoch.isCurrent(epoch) || !identical(_links[deviceId], link);

    if (autoConnect) {
      // Seamless reconnect: register a PENDING connection and let the OS
      // (CoreBluetooth on iOS) reconnect the moment the peripheral reappears.
      // connect() returns immediately here — the connectionState listener above
      // drives setup once actually connected. mtu must be null with autoConnect;
      // there is no timeout and no app-level retry loop (the OS holds it). Used
      // only for re-connecting a link that was previously healthy (a dropped,
      // known-good device), never for a first connect to a possibly-stale id.
      link.retryingConnect = false;
      _autoConnectId = deviceId;
      try {
        await device.connect(mtu: null, autoConnect: true);
      } catch (e) {
        // Same rule as the loop below: a superseded link is already someone
        // else's business, so it must not broadcast over the link that
        // replaced it.
        if (superseded()) throw supersededConnectError();
        await _teardown(link, emitDisconnected: true);
        rethrow;
      }
      return;
    }

    // D.4: platform-gate the retry. Android BLE frequently fails the FIRST
    // connect attempt (connects then immediately disconnects) and fails fast on
    // a stale handle, so retrying a few times lets the user tap only once. iOS
    // has no native connect timeout and a stale NSUUID never resolves, so a
    // single short-timeout attempt surfaces the error in seconds instead of
    // multiplying the freeze. Suppress teardown on transient drops during the
    // (Android) retry window — and ONLY that. FB-53: this flag no longer
    // doubles as the filter on the plugin's replayed subscription value, which
    // is why iOS (attempts = 1) is no longer defenceless against it. See
    // [linkActionFor].
    final isIOS = Platform.isIOS;
    final attempts = connectAttemptsFor(isIOS: isIOS);
    final effTimeout = timeout ?? connectTimeoutFor(isIOS: isIOS);
    link.retryingConnect = attempts > 1;
    Object? lastErr;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      // Not before attempt 1: nothing has awaited since [epoch] was captured.
      if (attempt > 1 && superseded()) break;
      try {
        // mtu:null => no MTU negotiation (work within the default ATT MTU 23).
        await device.connect(mtu: null, timeout: effTimeout);
        lastErr = null;
        break;
      } catch (e) {
        lastErr = e;
        if (attempt < attempts) {
          await Future<void>.delayed(const Duration(milliseconds: 600));
        }
      }
    }
    link.retryingConnect = false;
    if (lastErr != null) {
      // Superseded: whoever superseded it has already torn this link down (a
      // displacing [connect] through [_dropAllLinks]) or is about to (a
      // [disconnect], which tears down and broadcasts on its own). Tearing
      // down again here is what used to end the NEW link's session. The
      // caller hears a cancellation, which [ConnectionController
      // .connectFailureError] already answers with "no error to show" — the
      // attempt did not fail, it was withdrawn.
      if (superseded()) throw supersededConnectError();
      await _teardown(link, emitDisconnected: true);
      throw lastErr;
    }
  }

  /// What a [connect] throws when a newer [connect] or a [disconnect] took its
  /// link over while it was still trying (2026-12-24 review).
  ///
  /// The plugin's own `connectionCanceled` code, on purpose: it is the one
  /// failure the controller's classifier already reads as "we withdrew this
  /// ourselves", so the superseded attempt files no error against its unit,
  /// does not count towards that unit's give-up run, and leaves the new
  /// link's state alone — where the plugin's `timeout` would have told the
  /// user an abandoned unit was unreachable.
  @visibleForTesting
  static FlutterBluePlusException supersededConnectError() =>
      FlutterBluePlusException(ErrorPlatform.fbp, 'connect',
          FbpErrorCode.connectionCanceled.index,
          'superseded by a newer connect or disconnect');

  /// design 0097: bring up a DEMO link. Same state sequence as a real one —
  /// `connecting` → `connected` → keep-alive → `ready` — so the controllers
  /// above cannot tell the difference, and no platform API is called.
  Future<void> _connectDemo(String deviceId, DemoKind kind) async {
    final link =
        _LinkState(deviceId: deviceId, device: null, session: _demoSession())
          ..peer = DemoPeripheral(kind);
    _installLink(link);
    _current = link;
    _setState(BleLinkState.connecting);
    final epoch = link.epoch.current;
    // A real connect takes a moment; an instant one would skip the
    // connecting state the UI is built to show.
    await Future<void>.delayed(demoConnectDelay);
    if (!link.epoch.isCurrent(epoch) || link.peer == null) return;
    _setState(BleLinkState.connected);
    _emitEvent('demo link up (${kind.id})', link: link);
    _startKeepAlive(link);
    _setState(BleLinkState.ready);
  }

  /// Bring up a link to a [SimulatedPeer] speaking [session] — the demo
  /// path (design 0097) with the protocol supplied by the caller instead of
  /// fixed to RCE, for exercising the seam without a radio (design 0099).
  ///
  /// Same lifecycle as a demo link: the previous link is torn down first, the
  /// state runs `connecting` → `connected` → `ready`, the keep-alive drives
  /// [ProtocolSession.nextPoll], and every write passes the gate in
  /// [_writeTo]. No GATT match: the caller has already chosen the protocol.
  @visibleForTesting
  Future<void> connectSimulated(String deviceId,
      {required ProtocolSession session, required SimulatedPeer peer}) async {
    _invalidateAllLinks();
    await disconnect();
    await stopScan();
    final link = _LinkState(deviceId: deviceId, device: null, session: session)
      ..peer = peer;
    _installLink(link);
    _current = link;
    _setState(BleLinkState.connecting);
    _setState(BleLinkState.connected);
    _startKeepAlive(link);
    _setState(BleLinkState.ready);
  }

  /// How long a demo connect sits in `connecting`.
  @visibleForTesting
  static Duration demoConnectDelay = const Duration(milliseconds: 600);

  /// How long a demo unit takes to answer a write.
  @visibleForTesting
  static Duration demoReplyDelay = const Duration(milliseconds: 40);

  /// Hand [frames] to [_onNotify] the way the radio would: after a short delay,
  /// in notification-sized chunks, so the reassembler is exercised as on a
  /// real link.
  void _deliverDemo(_LinkState link, List<List<int>> frames) {
    if (frames.isEmpty) return;
    final bytes = <int>[for (final f in frames) ...f];
    late final Timer t;
    t = Timer(demoReplyDelay, () {
      link.demoReplies.remove(t);
      if (link.peer == null) return;
      for (var i = 0; i < bytes.length; i += demoChunkBytes) {
        final end = math.min(i + demoChunkBytes, bytes.length);
        _onNotify(link, bytes.sublist(i, end));
      }
    });
    link.demoReplies.add(t);
  }

  /// The ATT payload of one notification at the default MTU 23.
  static const int demoChunkBytes = 20;

  /// Open a new epoch on every link that exists, invalidating any setup already
  /// mid-await. See [ConnectEpoch] and the note in [_links] on why an entry
  /// outlives its own teardown.
  void _invalidateAllLinks() {
    for (final link in _links.values) {
      link.epoch.begin();
    }
  }

  /// Take every entry out of [_links], tearing each one down on the way out.
  ///
  /// **The only removal path**, and the reason it exists is the invariant on
  /// [_links]: a link that leaves the map still owns its `connectionState` and
  /// notify subscriptions, its keep-alive timer, its reassembler, decoder, tick
  /// counter and write histogram — and nothing above the transport can reach it
  /// any more, so if the removal does not tear it down, nothing ever will.
  /// Removal and teardown are one statement here so they cannot drift apart
  /// again the way `_links.clear()` had drifted from `await disconnect()`.
  ///
  /// `emitDisconnected: false` because a displaced link is not a link-state
  /// transition anyone should see: [connect] publishes `connecting` in the same
  /// frame, and [dispose] is closing the stream. A drop is bookkeeping; the
  /// user-visible drop is [disconnect]'s.
  ///
  /// ⚠️ SYNCHRONOUS WHERE IT MATTERS. Everything that has to happen before the
  /// caller yields — the map write, and both `cancel()` calls inside
  /// [_teardown] — has happened by the time this returns; only *waiting* for
  /// the cancels to complete is deferred into the returned future. That is why
  /// [_installLink] can leave the future alone while [dispose], which is about
  /// to close the streams [_teardown] writes to, awaits it.
  Future<void> _dropAllLinks() {
    final dropped = _links.values.toList(growable: false);
    _links.clear();
    return Future.wait<void>(<Future<void>>[
      for (final link in dropped)
        // Teardown must not be able to abort the loop or surface as an
        // unhandled async error on the fire-and-forget path; a cancel that
        // fails still leaves the link out of the map and the timer stopped.
        _teardown(link, emitDisconnected: false).catchError(
            (Object e) => _emitEvent('link teardown failed: $e', link: link)),
    ]);
  }

  /// Make [link] the only entry of [_links], tearing down whatever it displaces.
  ///
  /// **The only insertion path**, so that "a link entered the map" and "the
  /// links it replaced were torn down" are the same event.
  ///
  /// ⚠️ THE TRAP, and the reason this does NOT ask the platform to disconnect
  /// what it displaces: the displaced link and the new one are typically THE
  /// SAME PHYSICAL CONNECTION to the same unit — that is how a doubled GATT
  /// setup arises at all, two `connect()` calls for one id. A `disconnect` on
  /// the way out would therefore drop the connection the new link is being
  /// built on, turning a data-doubling bug into a connectivity one.
  /// [_teardown] is safe to reuse here precisely because it touches nothing
  /// below Dart: it cancels THIS app's subscriptions and timers and forgets the
  /// handle. It also does not disable notifications on the peripheral, and must
  /// not — the new link wants them left on.
  ///
  /// Nor does it have to: a displaced link to a DIFFERENT unit has been let go
  /// by [_leaveCurrent], which [connect] awaits before it gets here. Until
  /// 2026-12-25 one could slip past that, installed by a [connect] that had been
  /// overtaken during its own wait, and the phone kept that unit. Such a connect
  /// gives way now, so the link that is displaced is always one that was there
  /// before the newest request was made.
  void _installLink(_LinkState link) {
    // Deliberately not awaited: this method must not yield (see the ⚠️ in
    // [connect]), and everything order-sensitive in [_dropAllLinks] has already
    // run by the time it returns.
    unawaited(_dropAllLinks());
    // design 0103: only a multi-link secondary ever turns tracking on.
    if (_trackWriteWindow) link.writeWindow = <int>[];
    _links[link.deviceId] = link;
  }

  Future<void> _onConnectionState(
      _LinkState link, BluetoothConnectionState s) async {
    // Phase 0 instrument, before anything can await: a backlogged event
    // delivered on thaw must be measured against the last pre-suspension tick.
    _checkExecGap('conn-state');
    // Capture WHY the link dropped (A: cross-platform disconnect diagnostics)
    // before anything decides what to do about it, and before a teardown can
    // clear the device handle. Reading it first is also what lets the reason
    // into the diagnostic line below — and the reason is itself evidence about
    // which kind of event this is. A real drop carries its own; a replayed
    // cache value carries the PREVIOUS drop's reason, or none at all
    // (`2026.08.03/004` 20:33:00.278 — a peripheral this install had never
    // connected to, reporting a disconnect with no code).
    final reason = link.device?.disconnectReason;
    final action = linkActionFor(s,
        sawConnected: link.sawConnected, retryingConnect: link.retryingConnect);
    _logConnectionState(link, s, reason, action);
    if (s == BluetoothConnectionState.disconnected) {
      _lastDisconnect = reason == null
          ? null
          : 'code=${reason.code} ${reason.description ?? ''}'.trim();
    }
    if (action == LinkAction.setup) {
      // Synchronously, and BEFORE the await. `_setupConnection` holds this
      // frame for the whole GATT budget (8 s discovery + 2 × 5 s CCCD enable),
      // and a genuine drop inside that window has to still read as a drop. Set
      // after the await, this flag would swallow one for up to ~18 s — which is
      // the very window FB-51 exists to shorten.
      link.sawConnected = true;
      await _setupConnection(link);
    } else if (action == LinkAction.teardown) {
      await _teardown(link, emitDisconnected: true);
    }
  }

  /// One always-on line per connection-state event (FB-53 / P2 instrument):
  ///
  ///     conn-state: <state> reason=<code|null> sub=<n>ms decision=<action>
  ///
  /// It carries three things no other line in a field capture can:
  ///
  ///   * `sub` — how old the `connectionState` subscription was when the event
  ///     landed. The plugin's replayed cache value arrives on the first
  ///     microtask, so it reads 0 ms; a radio event cannot.
  ///   * `decision` — including `ignore`, which by construction changes no
  ///     other state and would otherwise leave the log looking like the
  ///     listener never fired at all.
  ///   * `reason` — the disconnect code as it stood BEFORE teardown cleared
  ///     the handle.
  ///
  /// It is also the acceptance test for this whole fix: on the shipped build
  /// the count of `decision=teardown` lines with `sub=0ms` should be zero,
  /// against 906 in the corpus that produced the diagnosis.
  ///
  /// On [diagnostics], never [_emitEvent]: the latter goes to the raw-packet
  /// log, which is off by default and therefore absent from the field.
  void _logConnectionState(_LinkState link, BluetoothConnectionState s,
      DisconnectReason? reason, LinkAction action) {
    final sub = DateTime.now().difference(link.connSubAt).inMilliseconds;
    _diagnostics.emitIfOpen('conn-state: ${s.name} reason=${reason?.code ?? 'null'} '
        'sub=${sub}ms decision=${action.name}');
  }

  /// Discover services under [discoverTimeout], retrying once — two attempts of
  /// 8 s still bound the wait tighter than the single 15 s they replace.
  ///
  /// Each timeout is logged: a capture where discovery fails and then succeeds
  /// looks identical to one where it succeeded first time, unless the failures
  /// are written down.
  Future<List<BluetoothService>> _discoverServices(
          _LinkState link, BluetoothDevice device) =>
      withTimeoutRetry(
        device.discoverServices,
        timeout: discoverTimeout,
        attempts: discoverAttemptsFor(isIOS: Platform.isIOS),
        onFailure: (attempt, of, e) => _emitEvent(
            'service discovery attempt $attempt/$of failed: '
            '${gattSetupFailureReason(e)}',
            link: link),
      );

  /// Enable notifications under [notifyTimeout], retrying once — FB-45.
  ///
  /// The line this replaces was `await notify.setNotifyValue(true);`, bare, and
  /// it is the other half of the fault FB-23 fixed: an unowned timeout on a
  /// stream-listener code path, whose failure the app could only report after
  /// the plugin had already decided how long to wait.
  Future<void> _enableNotify(
          _LinkState link, BluetoothCharacteristic notify) =>
      withTimeoutRetry(
        () => notify.setNotifyValue(true),
        timeout: notifyTimeout,
        attempts: notifyAttempts,
        // The exception text is kept verbatim: `fbp-code: 1 | Timed out after
        // 15s` is the string eleven collected batches were grepped for, and the
        // prefix is what finally says WHICH setup step produced it.
        onFailure: (attempt, of, e) =>
            _emitEvent('notify enable attempt $attempt/$of failed: $e',
                link: link),
      );

  /// The connection priority asked of Android after every `ready`, or null to
  /// ask nothing — the default, and the behaviour of every build before this.
  ///
  /// Process-wide. ~~NOT persisted: an app restart returns to null, so an
  /// experiment cannot outlive the session it was chosen in.~~ Since schema
  /// v31 (owner ruling 2026-11-17) the choice is stored as
  /// `AppSettings.linkPace`; `AppServices.create` and the settings row copy it
  /// here via [priorityFor]. Android only
  /// (iOS has no such request). Merged from the `test/conn-priority` side
  /// build (`26111490`) on owner ruling 2026-11-16 — ROG Phone 9 Pro drops and
  /// battery reboots (feedback 2026.11.13/018, 2026.11.16/008, /012): the
  /// open question is whether a slower link pace stops them.
  static ConnectionPriority? connectionPriority;

  /// The stored 「連線節奏」 as the plugin's request; null = ask nothing.
  static ConnectionPriority? priorityFor(LinkPace? p) => switch (p) {
        null => null,
        LinkPace.lowPower => ConnectionPriority.lowPower,
        LinkPace.balanced => ConnectionPriority.balanced,
        LinkPace.high => ConnectionPriority.high,
      };

  /// Ask Android for [connectionPriority] on [link] and log the outcome as
  /// `conn-priority: requested=…`. The line is written for null too, so an
  /// export always says which pace was in force.
  Future<void> _applyConnectionPriority(
      _LinkState link, BluetoothDevice device) async {
    if (!Platform.isAndroid) return;
    final p = connectionPriority;
    if (p == null) {
      _emitEvent('conn-priority: requested=none', link: link);
      return;
    }
    try {
      await device.requestConnectionPriority(connectionPriorityRequest: p);
      _emitEvent('conn-priority: requested=${p.name} ok', link: link);
    } catch (e) {
      _emitEvent('conn-priority: requested=${p.name} failed: $e', link: link);
    }
  }

  /// Re-apply [connectionPriority] to the live link now (after the user picks
  /// a new value). No-op without a real live link.
  Future<void> applyConnectionPriorityNow() async {
    final link = _current;
    final device = link?.device;
    if (link == null || device == null || _state != BleLinkState.ready) return;
    await _applyConnectionPriority(link, device);
  }

  Future<void> _setupConnection(_LinkState link) async {
    final device = link.device;
    if (device == null || link.settingUp || _state == BleLinkState.ready) {
      return;
    }
    // FB-39: everything below this line writes state OTHER callers can also
    // reach, so it must not run if a newer connect has taken over while we were
    // awaiting. The epoch is this link's own, so a future third connect can
    // invalidate this setup without touching an unrelated link's.
    final epoch = link.epoch.current;
    link.settingUp = true;
    _setState(BleLinkState.connected);

    try {
      final services = await _discoverServices(link, device);
      // Superseded: a newer connection now owns the shared fields. Abandon
      // QUIETLY — no state change, and above all no teardown, which would tear
      // down the link the user actually asked for.
      if (!link.epoch.isCurrent(epoch)) return;
      link.writeChar = null;
      link.notifyChar = null;

      // design 0099 P2: the GATT table chooses the protocol. A session opens
      // only for EXACTLY ONE confirmed profile; candidates alone, or several
      // confirmed, open nothing and so write nothing (§3.4). Within the chosen
      // profile the characteristic rule is the one this method always used —
      // prefer the expected service, fall back to a full sweep — now in
      // [pickEndpoints].
      final snapshot = gattSnapshotOf(services);
      final choice = resolveProfile(_profiles, snapshot);
      final chosen = choice.profile;
      final pick =
          chosen == null ? null : pickEndpoints(snapshot, chosen.endpoints);
      if (pick != null) {
        link.writeChar =
            services[pick.writeService].characteristics[pick.writeChar];
        link.notifyChar =
            services[pick.notifyService].characteristics[pick.notifyChar];
      }

      // Diagnostic: dump the full GATT table (svc/char UUID + properties) to the
      // capture log. Confirmed the metadata burst (VADJ 0x30 / dealer 0x27) rides
      // the single notify char ace4 — there is NO second notify channel
      // (PROTOCOL.md §10.2), so we subscribe to ace4 only.
      _dumpGatt(link, services);

      final notify = link.notifyChar;
      if (chosen == null || link.writeChar == null || notify == null) {
        throw _noProfileError(choice, snapshot);
      }
      // `??=`: a link keeps its session for life, as it kept its decoder
      // before design 0099 — a second setup on the same link (not reachable
      // today; stated so it stays harmless) must not blank the accumulated
      // sample.
      link.session ??= chosen.openSession();

      // Subscribe BEFORE the first write (PROTOCOL.md §2). setNotifyValue(true)
      // writes the CCCD enable value [0x01, 0x00].
      final mySub = notify.onValueReceived.listen((c) => _onNotify(link, c));
      link.notifySub = mySub;
      await _enableNotify(link, notify);

      // Second guard: the CCCD write is the other await this method spans.
      if (!link.epoch.isCurrent(epoch)) {
        // Reclaim only OUR subscription. If a newer setup has already replaced
        // the field, cancelling would silence the live device.
        if (identical(link.notifySub, mySub)) link.notifySub = null;
        await mySub.cancel();
        return;
      }

      _startKeepAlive(link);
      _setState(BleLinkState.ready);
      unawaited(_applyConnectionPriority(link, device));
    } catch (e) {
      // FB-23: do NOT rethrow. The only caller is a `connectionState` stream
      // listener, so a rethrow reaches no handler — it just becomes an
      // `Uncaught:` line, which is all the field capture ever showed. Write a
      // readable reason instead and let the disconnect drive the normal
      // reconnect path.
      _emitEvent('gatt setup failed: ${gattSetupFailureReason(e)}', link: link);
      if (link.epoch.isCurrent(epoch)) {
        await _releaseAfterSetupFailure(link, device);
        await _teardown(link, emitDisconnected: true);
      }
    } finally {
      link.settingUp = false;
    }
  }

  /// The error a GATT setup throws when no single profile owns the table.
  ///
  /// The no-match wording is kept byte-for-byte from before design 0099
  /// (`GATT characteristics not found (write=…, notify=…)`): field captures
  /// are grepped for it, and [gattSetupFailureReason] keys on it. For an
  /// RCE-only build the two flags mean exactly what they meant — whether the
  /// write / notify characteristic was found anywhere in the table.
  StateError _noProfileError(ProfileChoice choice, GattSnapshot snapshot) {
    switch (choice.resolution) {
      case ProfileResolution.candidatesOnly:
        return StateError(
            'no confirmed profile (candidates: ${choice.candidates.join(',')})');
      case ProfileResolution.ambiguous:
        return StateError(
            'ambiguous profiles (confirmed: ${choice.confirmed.join(',')})');
      case ProfileResolution.noMatch:
      case ProfileResolution.resolved:
        final uuids = {
          for (final svc in snapshot.services)
            for (final c in svc.characteristics) c.uuid
        };
        bool any(String Function(GattEndpoints e) f) => _profiles
            .any((p) => uuids.contains(normaliseUuid(f(p.endpoints))));
        return StateError('GATT characteristics not found '
            '(write=${any((e) => e.writeCharUuid)}, '
            'notify=${any((e) => e.notifyCharUuid)})');
    }
  }

  /// A plugin GATT table as plain values for the profiles (design 0099 P2).
  @visibleForTesting
  static GattSnapshot gattSnapshotOf(List<BluetoothService> services) =>
      GattSnapshot([
        for (final svc in services)
          GattServiceInfo(normaliseUuid(svc.uuid.str128), [
            for (final c in svc.characteristics)
              GattCharacteristicInfo(
                normaliseUuid(c.uuid.str128),
                read: c.properties.read,
                write: c.properties.write,
                writeWithoutResponse: c.properties.writeWithoutResponse,
                notify: c.properties.notify,
                indicate: c.properties.indicate,
              ),
          ]),
      ]);

  /// Actually drop the link after a failed GATT setup — FB-51 (e), design 0031.
  ///
  /// [_teardown] never did this. It cancels subscriptions and sets
  /// `link.device = null`, and `connect()`'s opening `await disconnect()` bails
  /// on `if (device == null) return` — which is the field it was just handed.
  /// So NOTHING in this app ever asked the platform to drop a link whose setup
  /// had failed. `2026.08.03/003` is what that looks like from outside: thirteen
  /// connections, no `ready`, no frames, for fourteen minutes, and the only
  /// thing that recovered it was the user killing the app — which is also the
  /// only thing that tears down the CBCentralManager.
  ///
  /// `queue: false` is REQUIRED here, not a tuning choice. The default takes the
  /// same `"global"` mutex the abandoned discovery is still holding, so the
  /// cancel would queue behind the very call it is cancelling and wait out the
  /// plugin's 15 s. flutter_blue_plus documents the flag for exactly this:
  /// "skipping to the front of the fbp operation queue, which is useful to
  /// cancel an in-progress connection attempt".
  ///
  /// Failure is swallowed on purpose: this runs on the way out of a path that
  /// has already failed, and every caller's next move is [_teardown] regardless.
  Future<void> _releaseAfterSetupFailure(
      _LinkState link, BluetoothDevice device) async {
    try {
      await dropLink(device);
    } catch (e) {
      _emitEvent('setup-failure disconnect failed: $e', link: link);
    }
  }

  /// The platform call [_releaseAfterSetupFailure] makes, on its own so a test
  /// can stand in for it — a real `disconnect` needs a radio, and the thing
  /// worth locking down is that the failure path does not rethrow.
  ///
  /// ⚠️ The two arguments are the whole point and neither is a default:
  /// `queue: false` skips the mutex the abandoned discovery still holds, and the
  /// timeout replaces a 35 s wait nobody is left to care about.
  @visibleForTesting
  Future<void> dropLink(BluetoothDevice device) => device.disconnect(
        queue: false,
        timeout: setupFailureDisconnectTimeout.inSeconds,
      );

  /// Handle a notification chunk from [link]'s notify characteristic.
  void _onNotify(_LinkState link, List<int> chunk) {
    // Phase 0 instrument: a notify is the event most likely to end a
    // suspension window once a background mode exists, and today it is what
    // bounds the window from the app side. One line per gap — the first
    // backlogged chunk re-ticks the tracker, so the rest stay quiet.
    _checkExecGap('notify');
    if (link.pollPausedAt != null) link.rxDuringPause++;
    // Phase 1 (design 0047 §3.2): while backgrounded on iOS this notify IS the
    // execution window — ride it with a keep-alive write when the last
    // successful one is a full interval old, so the device keeps streaming
    // without the frozen timer. The in-flight check is the same re-entrancy
    // rule the timer path obeys (and keeps the paced-send count honest); the
    // pacer's own debounce is what turns a thawed backlog into ONE send
    // (FB-53 / R2). `_sendKeepAlive` still ticks [_execGap] first, so the
    // Phase 0 "Dart executed" heartbeat semantics are identical on both paths.
    if (!link.keepAliveInFlight &&
        _pacer.shouldSend(
            lastWriteOk: link.lastKeepAliveOkAt, now: DateTime.now())) {
      unawaited(_sendKeepAlive(link));
    }
    _packets.emitIfOpen(BlePacketEvent(LogDirection.rx, List<int>.unmodifiable(chunk),
        deviceId: link.deviceId));
    final session = link.session;
    if (session == null) return;
    final infoBefore = session.metadata;
    final emitted = session.ingest(chunk, DateTime.now());
    if (emitted) {
      // 🔴 FB-88 / design 0078 (M1-b): stamp WHOSE frame this is on the way
      // out. This is the ONE place a telemetry sample leaves this service, and
      // `link` — the per-device state the whole class is keyed by — is right
      // here. Publishing without it is what flattened a per-device transport
      // into an anonymous stream, and an anonymous stream is what let a
      // torn-down link's frames be measured against the NEXT unit's identity
      // yardstick: the controller's design 0068 (C) guard, which is FB-25's
      // fix, then dropped a perfectly good link as `wrong_device`. Two field
      // teardowns, 49 ms and 3,240 ms wide, are the window (`2026.08.18/008`).
      //
      // ⚠️ Stamped with `copyWith` here rather than carried inside the decoder
      // on purpose. The decoder is per link but knows nothing about ids, and
      // the instance it accumulates is the SAME object `currentSample` hands
      // out — mutating identity into it would put a transport fact inside the
      // decode. `copyWith` leaves the accumulation untouched and gives the
      // stream its own stamped view.
      // Spelled out rather than through [_EmitIfOpen.emitIfOpen]: FB-88 T1b pins this as the
      // ONE `_telemetry.add(` site, and that pin is what keeps it stamped.
      if (!_telemetry.isClosed) _telemetry.add(session.sample.copyWith(deviceId: link.deviceId));
    }
    // Device-metadata side-channel. On the open build
    // the Noop parser never changes it, so this never fires.
    if (!identical(infoBefore, session.metadata)) {
      _deviceMetadata.emitIfOpen(session.metadata);
    }
  }

  /// Emit a diagnostic note line into the packet log (an EVT row), attributed to
  /// [link] when there is one.
  void _emitEvent(String message, {_LinkState? link}) {
    _packets.emitIfOpen(BlePacketEvent(LogDirection.event, const [],
        note: message, deviceId: link?.deviceId));
  }

  /// Dump every service/characteristic (UUID + property flags) to the log, so a
  /// second notify channel is visible. Diagnostic only.
  void _dumpGatt(_LinkState link, List<BluetoothService> services) {
    _emitEvent('GATT dump: ${services.length} service(s)', link: link);
    for (final svc in services) {
      for (final c in svc.characteristics) {
        final p = c.properties;
        final flags = [
          if (p.read) 'R',
          if (p.write) 'W',
          if (p.writeWithoutResponse) 'w',
          if (p.notify) 'N',
          if (p.indicate) 'I',
        ].join();
        _emitEvent('GATT svc=${svc.uuid.str} char=${c.uuid.str} [$flags]',
            link: link);
      }
    }
  }

  /// Disconnect the current device and reset state. A [connect] that has not
  /// got to its unit yet is called off.
  Future<void> disconnect() {
    _asks++;
    return _leaveCurrent();
  }

  /// [disconnect], on the way to [next] if there is one.
  Future<void> _leaveCurrent({String? next}) async {
    // FB-39: bump before the early return too. A disconnect requested while a
    // setup is mid-await must invalidate it even when the plugin handle has
    // already been cleared — that is exactly the window the guard exists for,
    // and it is why a [_LinkState] outlives its own teardown.
    _invalidateAllLinks();
    final link = _current;
    final device = link?.device;
    if (link == null || (device == null && link.peer == null)) {
      // Not for [next], which is about to be asked for again: taken back, the
      // phone would stop waiting for it in between.
      //
      // Not awaited either. The plugin keeps the order anyway, and this can
      // wait up to 10 s for another unit's connect. Meanwhile the screen would
      // show nothing of the tap that brought us here, and a second tap would
      // overtake it.
      if (_autoConnectId != next) unawaited(withdrawAutoConnect());
      return;
    }
    // 2026-12-24 review (BLE-02): a link that has not reached `ready` is
    // cancelled, not queued. Read before the state below overwrites it.
    final beforeReady = link.settingUp ||
        _state == BleLinkState.connecting ||
        _state == BleLinkState.connected;
    _setState(BleLinkState.disconnecting);
    try {
      if (device != null) {
        _autoConnectId = null; // the call below takes that back as well
        await _disconnectDevice(device, beforeReady: beforeReady);
      }
    } catch (_) {
      // Ignore: teardown still proceeds via the connectionState callback.
    }
    await _teardown(link, emitDisconnected: true);
  }

  /// Take back what the phone was asked to do by itself ([_autoConnectId]),
  /// once the link it was asked for is gone. A link that is up, or being made,
  /// is [disconnect]'s to end.
  ///
  /// 2026-12-24 review: nothing did this. The phone went on reconnecting a unit
  /// the app had given up on, and held a link that nobody here was reading.
  Future<void> withdrawAutoConnect() async {
    final id = _autoConnectId;
    if (id == null || connectedDeviceId == id) return;
    _autoConnectId = null;
    try {
      await _disconnectDevice(BluetoothDevice.fromId(id), beforeReady: true);
    } catch (_) {
      // The plugin has forgotten the unit by then, whatever the phone answers.
    }
  }

  /// The units the phone is connected to although nothing in this process has
  /// asked for them (iOS).
  ///
  /// When iOS ends the app it keeps the app's links, goes on with the connects
  /// that were pending, and gives them all to the next launch
  /// ([enableStateRestoration]). The plugin reports them, but only [connect]
  /// listens for that, so until it is called such a link carries nothing.
  List<String> get keptLinks => [
        for (final d in FlutterBluePlus.connectedDevices)
          if (!_askedFor.contains(d.remoteId.str)) d.remoteId.str,
      ];

  /// One event each time [keptLinks] has become longer.
  Stream<void> get onKeptLink =>
      FlutterBluePlus.events.onConnectionStateChanged.where((e) =>
          e.connectionState == BluetoothConnectionState.connected &&
          !_askedFor.contains(e.device.remoteId.str));

  /// Have the phone let go of [id], one of [keptLinks].
  Future<void> dropKeptLink(String id) async {
    try {
      await _disconnectDevice(BluetoothDevice.fromId(id), beforeReady: true);
    } catch (_) {
      // Gone by itself, or the radio is: either way it is no link any more.
    }
  }

  /// The platform call [disconnect] makes (2026-12-24 review, BLE-02).
  ///
  /// [beforeReady] — the link is still connecting, or connected and still
  /// being set up. Then the request is a CANCEL, and it is made exactly the
  /// way [dropLink] makes it, for the reason given there: flutter_blue_plus's
  /// default `queue: true` takes the `"global"` mutex, which an in-flight
  /// connect holds until it times out (up to 20 s on Android) and an abandoned
  /// discovery holds for the plugin's 15 s. Queued behind them, a tap on
  /// "disconnect" — or the disconnect at the top of [connect] when the user
  /// switches units — sat in `disconnecting` for that long, and the stale
  /// attempt kept the mutex ahead of the next unit's setup. `queue: false`
  /// skips that mutex ("useful to cancel an in-progress connection attempt",
  /// in the plugin's own words) and the bounded timeout replaces its 35 s.
  ///
  /// Once `ready`, nothing of ours should be holding the mutex for long and
  /// a queued disconnect lets an in-flight write finish first, so that case is
  /// left exactly as it was: the plugin's defaults.
  Future<void> _disconnectDevice(BluetoothDevice device,
      {required bool beforeReady}) {
    if (!beforeReady) return device.disconnect();
    return device.disconnect(
      queue: false,
      timeout: setupFailureDisconnectTimeout.inSeconds,
    );
  }

  /// Fold one successful write's duration into [link]'s histogram, and emit the
  /// running summary every [writeStatsEvery] writes.
  ///
  /// Cumulative rather than per-window: the last line of a session is then the
  /// whole session, which is what an offline reader wants. Reading two lines
  /// and subtracting is still possible; reconstructing a total from windows
  /// that a disconnect may have truncated is not.
  void _recordWriteDuration(_LinkState link, int ms, {bool intoWindow = true}) {
    final window = link.writeWindow;
    if (window != null && intoWindow) {
      window.add(ms);
      if (window.length > writeWindowSize) window.removeAt(0);
    }
    link.writeOkCount++;
    link.writeMsTotal += ms;
    if (ms > link.writeMsMax) link.writeMsMax = ms;
    var i = 0;
    while (i < writeStatsBucketsMs.length && ms >= writeStatsBucketsMs[i]) {
      i++;
    }
    link.writeMsBuckets[i]++;
    if (link.writeOkCount % writeStatsEvery == 0) _emitWriteStats(link);
  }

  /// One greppable line: `keep-alive write ms: n=… avg=… max=… [<100:0 …]`.
  void _emitWriteStats(_LinkState link) {
    if (link.writeOkCount == 0 ||
        link.writeOkCount == link.writeStatsReported) {
      return;
    }
    link.writeStatsReported = link.writeOkCount;
    final b = StringBuffer();
    for (var i = 0; i < link.writeMsBuckets.length; i++) {
      if (i > 0) b.write(' ');
      final edge = i < writeStatsBucketsMs.length
          ? '<${writeStatsBucketsMs[i]}'
          : '>=${writeStatsBucketsMs.last}';
      b.write('$edge:${link.writeMsBuckets[i]}');
    }
    final avg = (link.writeMsTotal / link.writeOkCount).round();
    _emitEvent(
        'keep-alive write ms: n=${link.writeOkCount} avg=$avg '
        'max=${link.writeMsMax} [$b]',
        link: link);
  }

  Future<void> _teardown(_LinkState link,
      {required bool emitDisconnected}) async {
    // Any GATT setup still in flight for this link abandons at its next
    // checkpoint (FB-39's epoch, see [_setupConnection]). Cancelling
    // subscriptions is not sufficient on its own, because a setup that has not
    // reached them yet will simply create them again: it resumes with a
    // `services` list fetched before the link died, subscribes notify, starts
    // the keep-alive and publishes `ready` — a link that was torn down, back
    // on its feet with nothing pointing at it. That is the second half of the
    // 2026-08-13 double-setup fault; the drop path closes the map side of it
    // (see [_dropAllLinks]) and this line closes the time side.
    //
    // Every other caller wanted this too and only got it by accident: a real
    // disconnect arriving mid-setup used to let that setup finish and re-arm a
    // dead handle, and `disconnect()` had to bump the epoch itself beforehand
    // to prevent the same thing.
    link.epoch.begin();
    // Flush the histogram before the link goes quiet: a session shorter than
    // writeStatsEvery would otherwise report nothing at all, and short sessions
    // are exactly the ones a slow unit produces.
    _emitWriteStats(link);
    final pausedAt = link.pollPausedAt;
    if (pausedAt != null) {
      _emitEvent(
          'link lost while paused id=${shortDeviceHash(link.deviceId)} '
          'paused_ms=${clock.now().difference(pausedAt).inMilliseconds} '
          'rx_during_pause=${link.rxDuringPause}',
          link: link);
      link.pollPausedAt = null;
    }
    link.keepAlive?.cancel();
    link.keepAlive = null;
    link.keepAliveTick = 0;
    // 🔴 2026-12-24 review: the two resets below and the state broadcast at the
    // end are SERVICE-wide — they describe whichever link the service is on
    // now — so only the current link's teardown may make them. A link that
    // has already been replaced cleans up what is its own and nothing else;
    // its teardown used to reset the new link's exec-gap clock, switch off
    // the new link's notify-driven pacing and publish `disconnected` over a
    // link that was alive. (A link being displaced by [_installLink] is still
    // [_current] at this point, so that path behaves exactly as before.)
    final wasCurrent = identical(_current, link);
    if (wasCurrent) {
      // The tick source above just stopped; without this, the idle stretch
      // until the next connection's events would read as an execution gap.
      _execGap.reset();
      // A dead link has no notify path to pace. Closing the window here
      // (rather than waiting for the controller to observe the disconnect)
      // also puts the `bg-keepalive:` summary next to the teardown lines that
      // explain it. The controller re-arms on the next `ready` if the app is
      // still backgrounded.
      setNotifyDrivenKeepAlive(false);
    }
    // BOTH cancels are STARTED here, in this method's synchronous prefix, and
    // awaited together at the bottom. Cancelling a subscription stops delivery
    // to it at the moment `cancel()` is called, not when its future completes,
    // so starting both before the first yield is what lets [_dropAllLinks] be
    // safe to call without awaiting: a link removed from `_links` is deaf
    // before the caller's frame ends. `await`-ing the first cancel here — as
    // this method used to — would have pushed the connectionState cancel one
    // microtask past the removal, which is one microtask of a link that is
    // dropped and still listening.
    final notifyCancelled = link.notifySub?.cancel();
    link.notifySub = null;
    link.keepAliveWriteFailed = false;
    final connCancelled = link.connSub?.cancel();
    link.connSub = null;
    link.writeChar = null;
    link.notifyChar = null;
    // Clears "connected" for the getters, but keeps the object: the decoder
    // behind `currentSample` and the epoch behind `disconnect()` both have to
    // survive this, exactly as the service-level fields used to.
    link.device = null;
    for (final t in link.demoReplies) {
      t.cancel();
    }
    link.demoReplies.clear();
    link.peer = null;
    link.settingUp = false;
    link.session?.discardPartial();
    await notifyCancelled;
    await connCancelled;
    // Asked again rather than reusing [wasCurrent]: the two awaits above are
    // long enough for a newer [connect] to install its link, and the state is
    // that link's from then on.
    if (emitDisconnected && identical(_current, link)) {
      _setState(BleLinkState.disconnected);
    }
  }

  // ---------------------------------------------------------------------------
  // Keep-alive
  // ---------------------------------------------------------------------------

  void _startKeepAlive(_LinkState link) {
    link.keepAlive?.cancel();
    link.keepAliveTick = 0;
    // Tick immediately so telemetry starts without waiting a full second. The
    // first tick sends `!#`, which every device answers with device-type/SOC.
    unawaited(_sendKeepAlive(link));
    // design 0099 P5: the session sets the cadence (RCE: 1 s, the same as
    // [keepAliveInterval], so the RCE wire is unchanged — the seam golden
    // pins it).
    link.keepAlive =
        Timer.periodic(link.session?.tickInterval ?? keepAliveInterval, (_) {
      unawaited(_sendKeepAlive(link));
    });
  }

  Future<void> _sendKeepAlive(_LinkState link) async {
    // Phase 0 instrument: this callback runs at 1 Hz while a link is up, so it
    // is the "Dart is executing" heartbeat the gap is measured against. Before
    // every early return, deliberately — a guarded tick still proves the
    // isolate ran.
    _execGap.tick(DateTime.now());
    if (link.writeChar == null && link.peer == null) return;
    // design 0103: a paused link writes only a sparse keep-alive, one poll per
    // [MultiLinkConfig.pausedKeepAliveEvery] (2026.11.16/006: zero writes let
    // a capacitor drop the link at ~240 s). `pollPausedAt` is null on every
    // link the multi-link experiment never touched, i.e. always in a normal
    // build, so this whole branch is inert there. Wall clock (`clock.now()`),
    // not a tick count: when the OS freezes the isolate and the ticks bunch
    // up, the first tick after the gap must still write.
    final pausedAt = link.pollPausedAt;
    if (pausedAt != null) {
      if (link.keepAliveInFlight) return;
      final since = link.pausedKeepAliveAt ?? pausedAt;
      if (clock.now().difference(since) < MultiLinkConfig.pausedKeepAliveEvery) {
        return;
      }
      link.pausedKeepAliveAt = clock.now();
    }
    // Re-entrancy guard. The timer fires every second but a write can hang far
    // longer — when Android suspends the app (screen off / background) BOTH
    // directions stall for minutes, then everything resumes at once. Without
    // this guard each stalled second queued another write, so a 2.5-minute
    // freeze piled up ~150 of them and they all landed on resume.
    //
    // Per link: the guard means "THIS link already has a write out". Shared, a
    // hung write on one unit would swallow every other unit's tick, and the
    // tick schedule below is exactly the thing that must not be skipped.
    if (link.keepAliveInFlight) return;
    link.keepAliveInFlight = true;
    link.keepAliveTick++;
    // design 0099 P1: what this tick says is the session's call; that it is
    // THIS link's session is what keeps the schedule per link (for RCE, the
    // power-bank input is this link's own latest 0x10 — see [RceSession]).
    // The transport still owns the tick count, the guard above and everything
    // below.
    final token = link.session?.nextPoll(link.keepAliveTick);
    if (token == null) {
      link.keepAliveInFlight = false;
      return;
    }
    final sw = Stopwatch()..start();
    try {
      await _writeTo(link, token, timeout: keepAliveWriteTimeout);
      // Debounce zero point for the notify-driven pacer (design 0047 Phase 1).
      // Stamped on success only — see [_LinkState.lastKeepAliveOkAt].
      link.lastKeepAliveOkAt = DateTime.now();
      // A sparse write during a pause stays out of the D5 window: it says
      // nothing about the 1 Hz load the rule judges, and one slow write a
      // minute must not decide the link's fate on resume (the D5 retry clears
      // the window anyway; the D1 resume does not).
      _recordWriteDuration(link, sw.elapsedMilliseconds,
          intoWindow: pausedAt == null);
      // Recovery is as diagnostic as the failure: it bounds how long the app
      // was actually unable to poll, which a lone failure line cannot.
      if (link.keepAliveWriteFailed) {
        _emitEvent(
            'keep-alive write recovered after '
            '${link.keepAliveFailures} consecutive failure(s)',
            link: link);
        link.keepAliveWriteFailed = false;
        link.keepAliveFailures = 0;
      }
    } catch (e) {
      // A failed keep-alive usually means the link dropped; the connectionState
      // callback handles teardown. Surface it once to the diagnostic log — a
      // silent catch here previously hid a write-mode bug that suppressed the
      // metadata burst.
      link.keepAliveFailures++;
      if (!link.keepAliveWriteFailed) {
        link.keepAliveWriteFailed = true;
        // The elapsed time separates "the device rejected it" (fails fast) from
        // "nothing came back" (runs to the timeout) — the 2026-07-27 stalls were
        // the latter, and only the duration says so.
        _emitEvent(
            'keep-alive write failed after ${sw.elapsedMilliseconds}ms: $e',
            link: link);
      }
    } finally {
      link.keepAliveInFlight = false;
    }
  }

  /// Consecutive keep-alive write failures outstanding; 0 when healthy.
  ///
  /// Exposed rather than invented: this counter already existed and was only
  /// ever written to the diagnostic log. It is the honest explanation for a
  /// device class
  /// that never resolves — `0x10` answers the 1 Hz `#` poll, so a poll that
  /// cannot be written is never answered, while notifications subscribed
  /// earlier keep streaming and the link still reports ready (PROTOCOL.md
  /// §10.2). Surfacing it lets the UI say "connection unstable, retrying"
  /// instead of the useless "cannot determine device type".
  ///
  /// It also settles what NOT to build: re-sending `!#` on a stall was the
  /// original proposal, but `!#` is itself a write, so in the only case that
  /// needs it the resend fails too.
  int get keepAliveFailures => _current?.keepAliveFailures ?? 0;

  // ---------------------------------------------------------------------------
  // design 0103 — multi-link experiment hooks
  //
  // Inert unless called, and only `MultiLinkController` calls them, on BleService
  // instances it owns (one per secondary link). The primary instance is never
  // paused and never tracks a window, so a normal build runs none of this.
  // ---------------------------------------------------------------------------

  /// Size of the rolling write window (design 0103 D5 ①: last 60 writes).
  static const int writeWindowSize = 60;

  /// Keep a rolling window of keep-alive write durations on links created from
  /// now on (and the current one), for [recentWriteAvgMs].
  bool get trackWriteWindow => _trackWriteWindow;
  bool _trackWriteWindow = false;
  set trackWriteWindow(bool v) {
    _trackWriteWindow = v;
    final link = _current;
    if (link != null) link.writeWindow = v ? (link.writeWindow ?? <int>[]) : null;
  }

  /// Mean of the current link's last [writeWindowSize] write durations, or
  /// null until the window is full (a half-empty window would let one slow
  /// write right after connect demote a healthy unit).
  int? get recentWriteAvgMs {
    final w = _current?.writeWindow;
    if (w == null || w.length < writeWindowSize) return null;
    return w.reduce((a, b) => a + b) ~/ w.length;
  }

  /// Forget the window — used when a demoted link is given another chance, so
  /// it is judged on writes made after the retry, not the ones that demoted it.
  void resetWriteWindow() => _current?.writeWindow?.clear();

  /// When the current link's poll was paused, or null.
  DateTime? get pollPausedAt => _current?.pollPausedAt;

  /// Stop writing the 1 Hz poll on the current link; keep the link and its
  /// notify subscription. A sparse poll still goes out every
  /// [MultiLinkConfig.pausedKeepAliveEvery] (2026.11.16/006) so the unit's own
  /// idle timer never fires. Returns false when there is no live link or it is already
  /// paused. [reason] goes into the `link paused` diagnostic line.
  bool pausePolling({required String reason}) {
    final link = _current;
    if (link == null ||
        (link.device == null && link.peer == null) ||
        link.pollPausedAt != null) {
      return false;
    }
    link.pollPausedAt = clock.now();
    link.pausedKeepAliveAt = null;
    link.rxDuringPause = 0;
    _emitEvent('link paused id=${shortDeviceHash(link.deviceId)} reason=$reason',
        link: link);
    return true;
  }

  /// End a [pausePolling] window; the first poll goes out at once, as
  /// [_startKeepAlive] does, so gated fields refill within one tick.
  void resumePolling() {
    final link = _current;
    final pausedAt = link?.pollPausedAt;
    if (link == null || pausedAt == null) return;
    link.pollPausedAt = null;
    _emitEvent(
        'link resumed id=${shortDeviceHash(link.deviceId)} '
        'paused_ms=${clock.now().difference(pausedAt).inMilliseconds} '
        'rx_during_pause=${link.rxDuringPause}',
        link: link);
    unawaited(_sendKeepAlive(link));
  }

  /// True while the keep-alive write path is known to be broken.
  bool get keepAliveWriteFailed => _current?.keepAliveWriteFailed ?? false;

  // ---------------------------------------------------------------------------
  // Outbound commands
  // ---------------------------------------------------------------------------

  /// Write raw bytes to the write characteristic. Throws [StateError] if not
  /// connected.
  ///
  /// The write char (ace3) advertises **Write (with response, 0x08)** but NOT
  /// Write-Without-Response (0x04). Forcing `withoutResponse: true` throws on
  /// flutter_blue_plus, which silently killed every keep-alive `#` (so the
  /// device never got the poke that triggers the connect metadata burst — VADJ /
  /// serial). Pick the mode from the characteristic's actual properties.
  Future<void> writeCommand(List<int> bytes, {Duration? timeout}) =>
      _writeTo(_current, bytes, timeout: timeout);

  /// Write to ONE link's write characteristic. [writeCommand] is this with the
  /// current link filled in; the keep-alive passes its own link so a tick can
  /// never be delivered to a unit other than the one it was scheduled for.
  Future<void> _writeTo(_LinkState? link, List<int> bytes,
      {Duration? timeout}) async {
    // design 0099 §3.5 — THE write gate. Every write this service makes, the
    // keep-alive included, passes this point and nothing else reaches the
    // radio ([BluetoothCharacteristic.write] is called below and nowhere
    // else in this file). A read-only protocol is therefore read-only by
    // construction: its session says no here, and no caller can route around
    // it. The refusal line carries no payload, on purpose.
    final session = link?.session;
    if (session == null) {
      if (link?.writeChar != null) {
        // Unreachable by construction (characteristics are only resolved
        // together with a session); stated so it stays that way.
        throw StateError('writeCommand: link has no protocol session');
      }
    } else if (!session.allowsWrite(bytes)) {
      _emitEvent('write refused by profile (${bytes.length} bytes)',
          link: link);
      throw const ProfileWriteRefused();
    }
    final peer = link?.peer;
    if (peer != null) {
      _packets.emitIfOpen(BlePacketEvent(LogDirection.tx, List<int>.unmodifiable(bytes),
          deviceId: link!.deviceId));
      _deliverDemo(link, peer.answer(bytes));
      return;
    }
    final c = link?.writeChar;
    if (c == null) {
      throw StateError('writeCommand: not connected / write char unresolved');
    }
    // Use Write-Without-Response only when the char actually supports it;
    // ace3 does not, so fall back to Write (with response).
    final woResp = c.properties.writeWithoutResponse;
    await c.write(
      bytes,
      withoutResponse: woResp,
      timeout: (timeout ?? const Duration(seconds: 15)).inSeconds,
    );
    _packets.emitIfOpen(BlePacketEvent(LogDirection.tx, List<int>.unmodifiable(bytes),
        deviceId: link!.deviceId));
  }

  /// Switch mode (PROTOCOL.md §6.2): writes the mode sub-frame ++ auth
  /// sub-frame in one 15-byte write. [cb] is the device's dealer-derived echo
  /// (selector 0x27) and [pwSum] the cut-off password char-code checksum — both
  /// per-device runtime inputs, never hardcoded.
  ///
  /// SAFETY: the caller must gate which [mode] values are sent, and the gate is
  /// per CLASS, not per code — the code spaces do not overlap (see [ModeArg]).
  /// ⚠️ This sentence used to read "only the documented release (mode 0x06 +
  /// auth) is proven safe", which was wrong twice over: the release writes
  /// `0x00`, and `0x06` is a super-capacitor's self-check. Corrected
  /// 2026-08-28 with the rest of that misread (see [ModeArg.capacitorSelfCheck]).
  ///
  /// [expectDeviceId]: see [_refuseUnlessLinkedTo]. Omitted, nothing changes.
  Future<void> switchMode(int mode,
      {required int cb, required int pwSum, String? expectDeviceId}) async {
    final creds = AuthCredentials(cb: cb, pwSum: pwSum);
    _refuseUnlessLinkedTo(expectDeviceId);
    await writeCommand(_commands.switchMode(mode, creds));
  }

  /// 2026-12-24 review: when [expectDeviceId] is given and the current link is
  /// not that unit, log one line and throw [WriteTargetChanged] — nothing is
  /// written.
  ///
  /// The command methods take no link: they write to [_current] as it is at
  /// the moment of the call, so a flow that spans seconds (auth, a 2 s lead,
  /// the mode write, its read-back) would follow a change of primary link
  /// onto another unit. This is the check at the lowest layer that knows the
  /// link. It runs in the same synchronous step as [writeCommand]'s choice of
  /// link — nothing awaits in between — so the unit checked is the unit
  /// written to.
  void _refuseUnlessLinkedTo(String? expectDeviceId) {
    if (expectDeviceId == null || connectedDeviceId == expectDeviceId) return;
    _emitEvent('write refused: target changed', link: _current);
    throw const WriteTargetChanged();
  }

  /// Write the mode sub-frame alone, without auth (design 0099 P3: moved from
  /// `ConnectionController.switchModeOnly`, which built the bytes itself and
  /// wrote them raw). EXPERIMENTAL as it always was — see that method.
  Future<void> modeSet(int mode) => writeCommand(_commands.modeSet(mode));

  /// Write the `0x23` read-back poll (design 0099 P3: moved from
  /// `ConnectionController.pollMode`). [expectDeviceId]: see [switchMode].
  Future<void> modeReadBack({String? expectDeviceId}) async {
    _refuseUnlessLinkedTo(expectDeviceId);
    await writeCommand(_commands.modeReadBack());
  }

  /// Write the `0x2A` read-back poll (see `ConnectionController.pollAuth`).
  /// [expectDeviceId]: see [switchMode].
  Future<void> authReadBack({String? expectDeviceId}) async {
    _refuseUnlessLinkedTo(expectDeviceId);
    await writeCommand(_commands.readBack(Commands.auth));
  }

  /// Verify-auth standalone (live HCI capture): the 9-byte auth frame
  /// the reference app sends ~2 s before a bundled mode+auth.
  /// [expectDeviceId]: see [switchMode].
  Future<void> sendAuth(
      {required int cb, required int pwSum, String? expectDeviceId}) async {
    final creds = AuthCredentials(cb: cb, pwSum: pwSum);
    _refuseUnlessLinkedTo(expectDeviceId);
    await writeCommand(_commands.auth(creds));
  }

  // ⛔ **`setThresholds` / `setThresholdsRaw` deleted 2026-11-09 (design 0098
  // Q2).** `0x2B` is the unit's internal protection setting, and this app never
  // writes it (owner: 「2B本身的數值那個就是電池內的保護參數 這個不異動」).
  // Nothing had called them since FB-100; deleting them makes that structural.

  /// Send one scheduled keep-alive token on demand (advances the tick counter).
  /// No-op when nothing is connected, as it always was — the old body returned
  /// early on a null write characteristic.
  ///
  /// Also the resume liveness probe's opening move (design 0039 §3.1): back in
  /// the foreground, the app cannot tell a healthy link from one the OS
  /// reclaimed while it was suspended, because that path produces no disconnect
  /// event. Asking is the only way to find out, and waiting up to a second for
  /// the next tick wastes the part of the window the user is watching.
  ///
  /// Deliberately still subject to [_LinkState.keepAliveInFlight] like any
  /// other tick: if a write from before the suspension is still hanging, this
  /// returns without sending, the probe sees no telemetry and the link is
  /// dropped — which is the right answer. A hung write IS the symptom.
  Future<void> pokeKeepAlive() async {
    final link = _current;
    if (link == null) return;
    await _sendKeepAlive(link);
  }

  // ---------------------------------------------------------------------------

  void _setState(BleLinkState s) {
    if (_state == s) return;
    _state = s;
    _link.emitIfOpen(s);
  }

  /// Release all resources. The service is unusable afterwards.
  Future<void> dispose() async {
    // Awaited, unlike the [connect] path: the cancels have to be complete
    // before the controllers [_teardown] writes to are closed below.
    await _dropAllLinks();
    _current = null;
    await _scanSub?.cancel();
    _scanSub = null;
    await _telemetry.close();
    await _deviceMetadata.close();
    await _link.close();
    await _scan.close();
    await _packets.close();
    await _diagnostics.close();
  }
}

/// Every add to this service's own streams goes through here.
///
/// 🔴 2026.11.12/001: a secondary link (design 0103) is a whole [BleService]
/// that [dispose] closes while a connect or teardown may still be in flight;
/// the late `conn-state` / link-state add then threw `Bad state: Cannot add
/// new events after calling close` (5 uncaught in 16 minutes, each at a
/// release). Nobody is listening to a disposed service, so the event is
/// dropped. A live service is unaffected.
///
/// 🔴 2026-11-14: an EXTENSION, not `_emitTo<T>(StreamController<T> c, T v)`.
/// The function form inferred T from both arguments, so
/// `_emitTo(_scan, const [])` made T = `List<dynamic>`: legal under Dart's
/// covariant generics, rejected by the controller's `add` at run time with
/// a subtype error (quoted verbatim in
/// `test/scan_emits_typed_list_test.dart`). Every scan threw before reaching
/// the plugin (ROG Phone 9 Pro report, 0.7.51+26111340; regression from
/// c4443e4). As an extension, T is fixed by the receiver, so a bare literal
/// takes the controller's element type as its context.
extension _EmitIfOpen<T> on StreamController<T> {
  void emitIfOpen(T v) {
    if (!isClosed) add(v);
  }
}
