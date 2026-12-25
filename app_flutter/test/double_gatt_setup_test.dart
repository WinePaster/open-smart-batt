// Two GATT setups on one link — the invariant `BleService` claims, tested.
//
// ⚠️ THIS FILE CHANGED MEANING ON 2026-08-14. ⚠️
//
// It began (2026-08-13) as a characterization test. G2's assertions pinned the
// DEFECT: a green run there meant "two concurrent `connect()` calls still leave
// two live links, exactly as documented". The defect has now been FIXED, and
// **G2 has been inverted** — it asserts the remedy, one former symptom at a
// time, so each field observation below has a test that says it can no longer
// happen. G1 is untouched: those guards always held, and they still do.
//
// The original description is kept verbatim below, because a test that pins a
// remedy is unreadable without the thing it remedies.
//
// WHAT THIS IS ABOUT. A field capture (batch 2026.08.13/001) holds eighteen
// minutes in which ONE connection to ONE unit behaved as if it were two:
//
//   * every RX line written twice, byte for byte — 17,030 pairs;
//   * `GATT dump:` printed twice, 2 ms apart, on the same connection (the only
//     one of 28 dumps in that capture that did so);
//   * `conn-state: connected … sub=129ms decision=setup` printed twice, in the
//     same millisecond and with the SAME subscription age;
//   * and the decisive one, at teardown: TWO keep-alive write histograms with
//     DIFFERENT counts, `n=1075 avg=87 max=222` and `n=1078 avg=110 max=609`,
//     at one timestamp. Two counters that had each been accumulating for
//     eighteen minutes without knowing about the other.
//   * downstream: CSV `samples` per minute 2.48x the same unit's own baseline,
//     because two decoders were feeding one telemetry stream.
//
// `ble_service.dart` said this could not happen: "`_links` holds 0 or 1 entry —
// `connect()` still awaits `disconnect()` first, and no caller can ask for a
// second concurrent link". The map really does hold one entry. The claim that
// did not follow is the behavioural one, and this file is where it was decided
// rather than argued.
//
// THE DEFECT, as G2 pinned it on 2026-08-13: two `connect()` calls for the same
// id, issued before either had created its link, left TWO live `_LinkState`s.
// `connect()` opened with a bare `_links.clear()`, which dropped the first
// entry without cancelling anything it owned — `connectionState` subscription,
// notify subscription, keep-alive timer, reassembler, decoder, tick counter,
// write histogram — and `disconnect()` only ever tore down `_current`, which at
// the moment the second call ran was still null. Every one of the five field
// symptoms above followed from that one orphan.
//
// THE FIX (owner's ruling, option B): a link leaves `_links` only through
// `_dropAllLinks`, which tears down what it removes; `_installLink` is the only
// way in, and it goes through `_dropAllLinks` first. The invariant is
// **dropped ⇒ torn down**, which holds however many `connect()` calls race and
// whatever device each of them wants. The alternative that was rejected —
// making a second in-flight `connect()` a no-op — would have been wrong for the
// case where the second call names a DIFFERENT unit.
//
// 🔵 2026-12-25: the older of two such connects now ends before it creates a
// link at all, because the newer one says what is wanted. So `_dropAllLinks` has
// no live link of another connect to tear down any more. G2 asserts what it
// always did; the last tests of G3 are about the case that was left open, two
// connects that name DIFFERENT units.
//
// WHAT IS PINNED HERE NOW.
//
//   G1  the guards that always held: a second `connected` on a link already
//       setting up, and a second `connected` after `ready`, both start nothing.
//       A sequential second `connect()` really does tear the first link down.
//       UNCHANGED — these were green before the fix and are green after it.
//   G2  the hole, closed. Two concurrent `connect()` calls leave ONE live link:
//       one GATT setup, one decision per radio event, one log row per inbound
//       chunk, one keep-alive schedule, one write histogram. Each test names
//       the field symptom it now denies.
//
// ⚠️ INVERTED TESTS ROT INTO TAUTOLOGIES if they only count downwards, so every
// G2 test asserts BOTH halves: exactly one of the thing that used to be two,
// AND that the surviving link actually works (reaches `ready`, logs the chunk,
// writes its tick, reports its histogram). "Nothing happened at all" fails here
// just as loudly as "it happened twice".
//
// HOW IT IS DRIVEN. `BleService` talks to flutter_blue_plus, so the fake goes
// in one layer lower: `FlutterBluePlusPlatform.instance` is settable, and every
// call the service makes (connect / discover / CCCD enable / write) plus every
// event it listens for (connection state, discovered services, notifications)
// crosses that one interface. So the REAL `BleService.connect`, the REAL
// `_setupConnection` and the REAL keep-alive run here; only the radio is
// standing in. The harness is file-private, per this project's habit — see the
// header of `autoconnect_watchdog_background_test.dart`.
//
// CLEAN-ROOM: every expectation derives from this project's own source, the
// published flutter_blue_plus sources, and this project's own field captures.

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show
        BluetoothAdapterState,
        BluetoothDevice,
        FbpErrorCode,
        FlutterBluePlus,
        FlutterBluePlusException,
        Guid;
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/state/state.dart' show ConnectionController;

// ---------------------------------------------------------------------------
// The stand-in radio
// ---------------------------------------------------------------------------

/// One fake peripheral behind `FlutterBluePlusPlatform`.
///
/// ONE instance for the whole file, on purpose: `_initFlutterBluePlus()` is a
/// static one-shot that subscribes to whatever instance is installed the first
/// time any platform call is made, and those subscriptions are what maintain
/// `FlutterBluePlus._connectionStates` (which `discoverServices` consults
/// before it will run). A per-test instance would leave that bookkeeping wired
/// to a dead object. [reset] clears the counters instead.
final class _FakeRadio extends FlutterBluePlusPlatform {
  final _conn = StreamController<BmConnectionStateResponse>.broadcast();
  final _disc = StreamController<BmDiscoverServicesResult>.broadcast();
  final _rx = StreamController<BmCharacteristicData>.broadcast();
  final _written = StreamController<BmCharacteristicData>.broadcast();
  final _adapter = StreamController<BmBluetoothAdapterState>.broadcast();

  /// Never emits and never closes, which is the point. The base class returns
  /// `Stream.empty()`, and `setNotifyValue` takes `.first` of this stream
  /// BEFORE it learns whether there is a CCCD to wait for — on a closed stream
  /// that future completes with a "No element" error nobody is listening for.
  final _desc = StreamController<BmDescriptorData>.broadcast();

  /// Held open to keep a GATT setup suspended mid-discovery, so a second
  /// `connected` event can be delivered while the first setup is still in
  /// flight — the window `_LinkState.settingUp` exists to close.
  Completer<void>? discoverGate;

  /// Held open to keep a teardown of a PREVIOUS link suspended, which is how
  /// wide the window in G2 really is: `disconnect()` on a live handle waits for
  /// the platform, and the capture's two `connect →` lines are 1.9 s apart.
  Completer<void>? disconnectGate;

  int discoverCalls = 0;
  int notifyEnables = 0;

  /// How many times the app asked the PLATFORM to drop a connection.
  ///
  /// The instrument for the trap in the fix: the displaced link and the link
  /// replacing it are usually the same physical connection, so a teardown that
  /// reached for the radio would drop the connection the new link is being
  /// built on. Counting the calls is the only way to assert that it does not.
  int disconnectCalls = 0;

  final List<List<int>> writes = <List<int>>[];

  /// Units whose connect attempts FAIL: the platform accepts the request and
  /// then reports `disconnected` with a native GATT error, which is how an
  /// Android attempt that gives up looks to flutter_blue_plus — it throws out
  /// of `BluetoothDevice.connect`, and `BleService.connect` retries.
  ///
  /// 2026-12-24 review. Until this existed every connect in this file
  /// succeeded at once (see [connect]), so the retry loop, its failure branch
  /// and everything that can overtake it were the one stretch of the real
  /// connect path no test here could reach.
  final Set<String> failConnect = <String>{};

  /// Per-unit hold on the platform connect call: while the completer is open
  /// the request is "on the air", and the plugin keeps its `"disconnect"` and
  /// `"global"` mutexes for as long as it is — a stalled attempt, which is
  /// what an out-of-range unit costs on Android for up to 20 s.
  final Map<String, Completer<void>> connectHold = <String, Completer<void>>{};

  /// Every connect request that reached the platform, by remote id, in order.
  final List<String> connectRequests = <String>[];

  /// The native code a failed attempt reports (Android's GATT_ERROR).
  static const int failedConnectCode = 133;

  /// Units whose connect request the platform ACCEPTS and then never answers:
  /// the plugin has handed back its `"disconnect"` mutex but keeps `"global"`
  /// while it waits for the outcome — which is what an out-of-range unit looks
  /// like on Android for up to 20 s. Unlike [connectHold], a `queue: false`
  /// disconnect can get past this one, and that difference is what BLE-02 is
  /// about (2026-12-24 review). A disconnect request for such a unit cancels
  /// the attempt, as the native stack does.
  final Set<String> connectPending = <String>{};

  /// Withholds the ANSWER to a discovery request while open. The request
  /// itself returns at once, as a real platform channel does, so the plugin
  /// is left holding only `"global"` while it waits — unlike [discoverGate],
  /// which holds the platform call itself and with it the plugin's
  /// `"invokeMethod"` lock, which every other platform call (a disconnect
  /// included) has to take.
  Completer<void>? discoverReplyGate;

  /// The same for characteristic writes: the request returns, the
  /// "written" answer waits. Lets a test hold `"global"` on a `ready` link.
  Completer<void>? writeReplyGate;

  /// Writes whose answer [writeReplyGate] is withholding.
  int gatedWrites = 0;

  /// Per unit: how many of its NEXT connect attempts fail the way
  /// [failConnect] fails them; the attempt after that succeeds. An Android
  /// first attempt that gives up and a retry that gets through (G5).
  final Map<String, int> failFirstConnects = <String, int>{};

  /// Units whose connect requests are accepted and never answered, and whose
  /// cancel does not end them either — unlike [connectPending], every attempt
  /// against one of these runs out its timeout (G5).
  final Set<String> connectSilent = <String>{};

  /// Per unit: what the platform connect call itself throws. That is the only
  /// way an `autoConnect: true` request can fail, because the plugin does not
  /// wait for an outcome on that path (G5).
  final Map<String, Object> connectThrows = <String, Object>{};

  /// The `autoConnect` flag of every request in [connectRequests], in order.
  final List<bool> connectAutoFlags = <bool>[];

  final _connectRequested = StreamController<String>.broadcast();

  /// One event per connect request, sent as it reaches the platform and
  /// before any [connectHold] is awaited — so a test can wait for "attempt n
  /// is on the air" without a clock.
  Stream<String> get connectRequested => _connectRequested.stream;

  void reset() {
    discoverGate = null;
    disconnectGate = null;
    discoverCalls = 0;
    notifyEnables = 0;
    disconnectCalls = 0;
    writes.clear();
    failConnect.clear();
    connectHold.clear();
    connectRequests.clear();
    connectPending.clear();
    discoverReplyGate = null;
    writeReplyGate = null;
    gatedWrites = 0;
    failFirstConnects.clear();
    connectSilent.clear();
    connectThrows.clear();
    connectAutoFlags.clear();
  }

  // ---- events the app listens to ----

  @override
  Stream<BmConnectionStateResponse> get onConnectionStateChanged => _conn.stream;

  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices => _disc.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicReceived => _rx.stream;

  @override
  Stream<BmCharacteristicData> get onCharacteristicWritten => _written.stream;

  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged => _adapter.stream;

  @override
  Stream<BmDescriptorData> get onDescriptorWritten => _desc.stream;

  @override
  Stream<BmDescriptorData> get onDescriptorRead => _desc.stream;

  // ---- calls the app makes ----

  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;

  @override
  Future<BmBluetoothAdapterState> getAdapterState(
          BmBluetoothAdapterStateRequest request) async =>
      BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);

  /// `false` means "the connection state did not change", which is what stops
  /// `BluetoothDevice.connect` from blocking on a state event. The test decides
  /// when the radio reports `connected`, via [reportConnected] — that is what
  /// lets two setups be released at the same instant, the way one radio event
  /// delivered to two subscriptions does in the field.
  ///
  /// [failConnect], [connectHold] and the G5 knobs override this per unit.
  @override
  Future<bool> connect(BmConnectRequest request) async {
    final id = request.remoteId.str;
    connectRequests.add(id);
    connectAutoFlags.add(request.autoConnect);
    // Which attempt this is for the unit, so each failure is told apart.
    final n = connectRequests.where((r) => r == id).length;
    _connectRequested.add(id);
    final hold = connectHold[id];
    if (hold != null) await hold.future;
    final thrown = connectThrows[id];
    if (thrown != null) throw thrown;
    if (connectPending.contains(id)) return true; // the outcome never comes
    if (connectSilent.contains(id)) return true; // …nor will it, ever
    final failsLeft = failFirstConnects[id] ?? 0;
    if (failsLeft > 0) failFirstConnects[id] = failsLeft - 1;
    if (failsLeft == 0 && !failConnect.contains(id)) return false;
    // `true` ("state changed") makes the plugin wait for the outcome, and the
    // outcome is already on its way: the plugin subscribed before calling us.
    _conn.add(BmConnectionStateResponse(
      remoteId: request.remoteId,
      connectionState: BmConnectionStateEnum.disconnected,
      disconnectReasonCode: failedConnectCode,
      disconnectReasonString: 'GATT_ERROR attempt $n',
    ));
    return true;
  }

  @override
  Future<bool> disconnect(BmDisconnectRequest request) async {
    disconnectCalls++;
    await disconnectGate?.future;
    if (connectPending.remove(request.remoteId.str)) {
      // The cancelled attempt ends the way the plugin expects a cancel to.
      _conn.add(BmConnectionStateResponse(
        remoteId: request.remoteId,
        connectionState: BmConnectionStateEnum.disconnected,
        disconnectReasonCode: bmUserCanceledErrorCode,
        disconnectReasonString: 'connection canceled',
      ));
    }
    return false;
  }

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) async {
    discoverCalls++;
    await discoverGate?.future;
    final reply = discoverReplyGate;
    if (reply != null) {
      unawaited(
          reply.future.then((_) => _disc.add(_gattTable(request.remoteId))));
      return true;
    }
    _disc.add(_gattTable(request.remoteId));
    return true;
  }

  /// `false` = "this characteristic has no CCCD", which is the plugin's own
  /// signal that there is no descriptor write to wait for. The app's CCCD
  /// timeout/retry policy is not what this file is about.
  @override
  Future<bool> setNotifyValue(BmSetNotifyValueRequest request) async {
    notifyEnables++;
    return false;
  }

  @override
  Future<bool> writeCharacteristic(
      BmWriteCharacteristicRequest request) async {
    writes.add(List<int>.unmodifiable(request.value));
    final answer = BmCharacteristicData(
      remoteId: request.remoteId,
      primaryServiceUuid: request.primaryServiceUuid,
      serviceUuid: request.serviceUuid,
      characteristicUuid: request.characteristicUuid,
      instanceId: request.instanceId,
      value: request.value,
      success: true,
      errorCode: 0,
      errorString: '',
    );
    final reply = writeReplyGate;
    if (reply != null) {
      gatedWrites++;
      unawaited(reply.future.then((_) => _written.add(answer)));
      return true;
    }
    _written.add(answer);
    return true;
  }

  // ---- what the radio says ----

  void reportConnected(String id) => _conn.add(BmConnectionStateResponse(
        remoteId: DeviceIdentifier(id),
        connectionState: BmConnectionStateEnum.connected,
        disconnectReasonCode: null,
        disconnectReasonString: null,
      ));

  void reportDisconnected(String id) => _conn.add(BmConnectionStateResponse(
        remoteId: DeviceIdentifier(id),
        connectionState: BmConnectionStateEnum.disconnected,
        disconnectReasonCode: 19,
        disconnectReasonString: 'peripheral closed the connection',
      ));

  /// One notification chunk on the notify characteristic — the event whose
  /// duplication is symptom #1 in the capture.
  void notify(String id, List<int> chunk) {
    final rid = DeviceIdentifier(id);
    _rx.add(BmCharacteristicData(
      remoteId: rid,
      primaryServiceUuid: null,
      serviceUuid: Guid(Gatt.serviceUuid),
      characteristicUuid: Guid(Gatt.notifyCharUuid),
      instanceId: 0,
      value: chunk,
      success: true,
      errorCode: 0,
      errorString: '',
    ));
  }
}

/// The unit's real GATT table, as `PROTOCOL.md` §3.1 describes it: one primary
/// service, a write characteristic that is Write-WITH-response only (the
/// without-response bit is genuinely absent on this hardware), and one notify
/// characteristic. Both under the vendor service, so `_setupConnection` takes
/// its preferred branch rather than the fallback sweep.
BmDiscoverServicesResult _gattTable(DeviceIdentifier rid) {
  BmCharacteristicProperties props({bool write = false, bool notify = false}) =>
      BmCharacteristicProperties(
        broadcast: false,
        read: false,
        writeWithoutResponse: false,
        write: write,
        notify: notify,
        indicate: false,
        authenticatedSignedWrites: false,
        extendedProperties: false,
        notifyEncryptionRequired: false,
        indicateEncryptionRequired: false,
      );

  final svc = Guid(Gatt.serviceUuid);
  return BmDiscoverServicesResult(
    remoteId: rid,
    services: <BmBluetoothService>[
      BmBluetoothService(
        remoteId: rid,
        primaryServiceUuid: null, // primary
        serviceUuid: svc,
        characteristics: <BmBluetoothCharacteristic>[
          BmBluetoothCharacteristic(
            remoteId: rid,
            primaryServiceUuid: null,
            serviceUuid: svc,
            characteristicUuid: Guid(Gatt.writeCharUuid),
            instanceId: 0,
            descriptors: <BmBluetoothDescriptor>[],
            properties: props(write: true),
          ),
          BmBluetoothCharacteristic(
            remoteId: rid,
            primaryServiceUuid: null,
            serviceUuid: svc,
            characteristicUuid: Guid(Gatt.notifyCharUuid),
            instanceId: 0,
            descriptors: <BmBluetoothDescriptor>[],
            properties: props(notify: true),
          ),
        ],
      ),
    ],
    success: true,
    errorCode: 0,
    errorString: '',
  );
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

/// A real [BleService] plus a recording of everything it emitted.
class _Rig {
  _Rig(this.radio) {
    ble = BleService();
    _packets = ble.packets.listen(packets.add);
    _diags = ble.diagnostics.listen(diagnostics.add);
  }

  static const String deviceId = 'unit-under-test';

  final _FakeRadio radio;
  late final BleService ble;
  late final StreamSubscription<BlePacketEvent> _packets;
  late final StreamSubscription<String> _diags;

  final List<BlePacketEvent> packets = <BlePacketEvent>[];
  final List<String> diagnostics = <String>[];

  Iterable<String> get notes =>
      packets.map((p) => p.note).whereType<String>();

  int countNotes(String prefix) =>
      notes.where((n) => n.startsWith(prefix)).length;

  int get rxEvents =>
      packets.where((p) => p.direction == LogDirection.rx).length;

  int get txEvents =>
      packets.where((p) => p.direction == LogDirection.tx).length;

  /// Let every pending microtask and zero-duration future run. The plugin's
  /// mutexes, its `newStreamWithInitialValue` replay and the service's own
  /// awaits are all microtask-scheduled, so this is the only clock most of
  /// these tests need.
  Future<void> settle() => pumpEventQueue(times: 60);

  /// Ends every test the same way: the peripheral goes away, which is what
  /// tears down whatever links are still live and returns the plugin's static
  /// connection-state cache to `disconnected` for the next test.
  ///
  /// It used to say "including any the service has lost track of", and that
  /// clause was doing real work while the defect was live: a dropped-but-live
  /// link had no owner, and only a radio event could still reach it. There are
  /// no such links now, which is the point of the fix — but the shutdown is
  /// still driven from the radio rather than from `dispose()` alone, because a
  /// teardown reached only through the service's own bookkeeping cannot show
  /// that there is nothing outside it.
  Future<void> shutdown() async {
    radio.reportDisconnected(deviceId);
    await settle();
    await _packets.cancel();
    await _diags.cancel();
    await ble.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final radio = _FakeRadio();

  setUpAll(() async {
    FlutterBluePlusPlatform.instance = radio;
    // Force `_initFlutterBluePlus()` now. It is a static one-shot, and it is
    // what keeps `FlutterBluePlus._connectionStates` current; running it here
    // also makes its connection-state listener the FIRST subscriber on the
    // fake's broadcast stream, so the cache is already updated by the time the
    // service's own link subscriptions see the same event. On a real device
    // the same ordering holds — the plugin initialises before any app code can
    // subscribe to a device.
    await FlutterBluePlus.isSupported;
  });

  setUp(radio.reset);

  // Put the plugin's STATIC connection-state cache back to `disconnected`.
  //
  // `_Rig.shutdown` already does this on the happy path, but a test that fails
  // before it gets there leaves `connected` in `FlutterBluePlus`'s cache — and
  // the next test's first `connectionState` value is READ from that cache and
  // replayed into the brand-new subscription. One failure would then show up in
  // an unrelated test as an extra `decision=setup`, which is exactly the shape
  // of evidence these tests count. A red run has to stay readable.
  tearDown(() async {
    radio.reportDisconnected(_Rig.deviceId);
    await pumpEventQueue(times: 10);
  });

  // -------------------------------------------------------------------------
  group('G1 — the guards that do hold', () {
    test('a second `connected` while setup is in flight starts nothing',
        () async {
      final rig = _Rig(radio);
      radio.discoverGate = Completer<void>();

      await rig.ble.connect(_Rig.deviceId);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(radio.discoverCalls, 1, reason: 'setup one is under way');

      // The event that arrives while `_setupConnection` is suspended on
      // discovery. `_LinkState.settingUp` is written synchronously, BEFORE the
      // first await in that method (ble_service.dart:962-970), which is the
      // only reason this second entry cannot get past the guard.
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(radio.discoverCalls, 1,
          reason: 'settingUp is set before the first await, so the re-entry '
              'has nothing to race');

      radio.discoverGate!.complete();
      await rig.settle();
      expect(rig.countNotes('GATT dump:'), 1);
      await rig.shutdown();
    });

    test('a second `connected` after ready starts nothing', () async {
      final rig = _Rig(radio);
      await rig.ble.connect(_Rig.deviceId);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.ready);

      // The other half of the same guard: `_state == BleLinkState.ready`. By
      // now `settingUp` is back to false, so this is the term doing the work.
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(radio.discoverCalls, 1);
      expect(rig.countNotes('GATT dump:'), 1);
      await rig.shutdown();
    });

    test('a SEQUENTIAL second connect() really does tear the first link down',
        () async {
      // This is the case the class doc describes correctly, and it is worth
      // pinning separately from the concurrent one below: the difference
      // between them is the whole finding.
      final rig = _Rig(radio);
      await rig.ble.connect(_Rig.deviceId);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();

      await rig.ble.connect(_Rig.deviceId); // awaited — the first link is gone
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();

      expect(rig.countNotes('GATT dump:'), 2,
          reason: 'two connections, one at a time');

      final before = rig.rxEvents;
      radio.notify(_Rig.deviceId, const [0xB8, 0x00]);
      await rig.settle();
      expect(rig.rxEvents - before, 1,
          reason: 'the first link\'s notify subscription was cancelled by the '
              'teardown inside the second connect()');
      await rig.shutdown();
    });
  });

  // -------------------------------------------------------------------------
  group('G2 — two concurrent connect() calls now leave ONE live link', () {
    /// Both calls issued in the same turn, before either has created its link.
    ///
    /// This is the reproduction, unchanged. The two calls run in lockstep
    /// across the identical prelude (`_invalidateAllLinks(); await
    /// disconnect(); await stopScan();`), so call 1 creates its `_LinkState`
    /// and subscribes to `connectionState` — and only THEN does call 2 reach
    /// the point where it takes the map over. `disconnect()` cannot help: it
    /// only ever looks at `_current`, and at the moment call 2 ran there was no
    /// link at all.
    ///
    /// What changed is that last step. Call 2 first came to displace call 1's
    /// link through `_installLink`/`_dropAllLinks`, which TEARS IT DOWN —
    /// cancelling its `connectionState` and notify subscriptions, stopping its
    /// keep-alive — instead of merely dropping it from the map. Since 2026-12-25
    /// call 1 does not get as far as a link. One `_links` entry, as always, and
    /// one live link to go with it.
    Future<_Rig> twoInFlightConnects() async {
      final rig = _Rig(radio);
      final first = rig.ble.connect(_Rig.deviceId);
      final second = rig.ble.connect(_Rig.deviceId);
      await Future.wait<void>([first, second]);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      return rig;
    }

    test('symptom 1 — the GATT setup runs ONCE on one connection', () async {
      final rig = await twoInFlightConnects();
      // Denies: `GATT dump: 1 service(s)` at 18:04:35.974 and again at .976,
      // one connection, 2 ms apart — the only such pair in 28 dumps.
      expect(radio.discoverCalls, 1);
      expect(radio.notifyEnables, 1,
          reason: 'one setup, so notifications are enabled once');
      expect(rig.countNotes('GATT dump:'), 1);
      // …and that one setup is a REAL one. Without this line a `connect()`
      // that quietly did nothing at all would satisfy every count above.
      expect(rig.ble.currentState, BleLinkState.ready);
      await rig.shutdown();
    });

    test('symptom 2 — one connection-state event is decided on ONCE', () async {
      final rig = await twoInFlightConnects();
      // Denies: two `conn-state: connected reason=null sub=129ms
      // decision=setup` lines at the same millisecond, with the SAME
      // subscription age — two subscriptions created in the same millisecond,
      // both handed the same radio event. The displaced link's subscription is
      // cancelled as it leaves the map, so there is only one left to hand
      // anything to.
      final setups = rig.diagnostics
          .where((d) => d.startsWith('conn-state: connected'))
          .where((d) => d.endsWith('decision=setup'))
          .length;
      expect(setups, 1, reason: 'one surviving subscription, one decision');
      await rig.shutdown();
    });

    test('symptom 3 — each inbound chunk is processed exactly ONCE', () async {
      final rig = await twoInFlightConnects();
      final before = rig.rxEvents;
      radio.notify(_Rig.deviceId, const [0xB8, 0x01, 0x02, 0x03]);
      await rig.settle();
      // Denies: 17,030 consecutive RX pairs, byte for byte identical, across
      // 19 minute buckets. Exactly one, not "at most one" — cancelling the
      // SURVIVING link's notify subscription by mistake would otherwise read
      // as a fix here.
      expect(rig.rxEvents - before, 1,
          reason: 'one notify subscription, one _onNotify call, one log row '
              'for one chunk on the wire');
      await rig.shutdown();
    });

    test('symptom 4 — ONE keep-alive schedule writes to the unit', () async {
      final rig = await twoInFlightConnects();
      // `_startKeepAlive` ticks immediately before arming its Timer, so the
      // tick-1 `!#` is observable without waiting out a real second. Two live
      // links meant two tick counters, each starting at 1, hence two `!#`.
      const extendedPoll = [0x21, 0x23];
      final firstTicks =
          radio.writes.where((w) => _sameBytes(w, extendedPoll)).length;
      expect(firstTicks, 1, reason: 'one tick counter, one tick-1 poll');
      expect(rig.txEvents, 1,
          reason: 'and the survivor really is polling — a link whose '
              'keep-alive never armed would also show no duplicate');
      await rig.shutdown();
    });

    test('symptom 5 — teardown reports ONE write histogram', () async {
      // THE DECISIVE ONE. From the capture, at a single timestamp:
      //   keep-alive write ms: n=1075 avg=87  max=222
      //   keep-alive write ms: n=1078 avg=110 max=609
      // Two totals that had each been accumulating for eighteen minutes. A
      // single link cannot produce that line twice with two different counts:
      // `_emitWriteStats` short-circuits on `writeOkCount == writeStatsReported`,
      // so a second call on ONE link is silent. That makes the count of these
      // lines a direct census of live links — and the census is now one.
      final rig = await twoInFlightConnects();
      final before = rig.countNotes('keep-alive write ms:');
      expect(before, 0, reason: 'nothing has torn down yet');

      radio.reportDisconnected(_Rig.deviceId);
      await rig.settle();

      expect(rig.countNotes('keep-alive write ms:'), 1,
          reason: 'one live link, one write counter, one histogram — and it '
              'is emitted at all, so the survivor had really been writing');
      // …and one decision on the way out, where the capture showed two.
      expect(
          rig.diagnostics
              .where((d) => d.startsWith('conn-state: disconnected'))
              .where((d) => d.endsWith('decision=teardown'))
              .length,
          1);
      await rig.shutdown();
    });

    test('displacing a link never touches the radio', () async {
      // THE TRAP IN THE FIX, pinned on its own because it is the one way this
      // repair could have made things worse. The displaced link and the link
      // replacing it are THE SAME PHYSICAL CONNECTION here — that is what "two
      // `connect()` calls for one id" means. So the teardown that closes the
      // hole has to be purely local: cancel this app's subscriptions and
      // timers, ask the platform for nothing. A `disconnect` on that path
      // would drop the connection the new link is being built on, trading
      // doubled data for a link that dies whenever the user taps twice.
      final rig = await twoInFlightConnects();
      expect(radio.disconnectCalls, 0,
          reason: 'nothing on the displacement path may reach the radio');

      // …and the connection is genuinely still usable, which a call count of
      // zero cannot show on its own.
      expect(rig.ble.currentState, BleLinkState.ready);
      final before = rig.rxEvents;
      radio.notify(_Rig.deviceId, const [0xB8, 0x07]);
      await rig.settle();
      expect(rig.rxEvents - before, 1, reason: 'the survivor still receives');
      await rig.shutdown();
    });

    test('the window is SECONDS wide when a previous link is being torn down',
        () async {
      // The shape the capture actually has, and the answer to "why did the
      // other five sub-5-second connect pairs not do this". The two calls do
      // NOT have to arrive in the same turn.
      //
      //   18:04:31.504  connect → …      ← call 1
      //   18:04:33.420  connect → …      ← call 2, 1.916 s later
      //
      // `connect()`'s first real step is `await disconnect()`, and on a link
      // that is still up that awaits the platform (flutter_blue_plus waits for
      // the disconnect confirmation, default 35 s). Call 1 parks there. Call 2
      // arrives, reads the SAME `_current` — whose handle call 1 has not
      // cleared yet, because `_teardown` runs only after the await returns —
      // and parks behind it on the plugin's `"disconnect"` mutex. When the
      // platform finally answers, the two resume nose to tail, and call 2
      // takes the map over after call 1 has already built its link.
      //
      // So the precondition is not "two taps in the same millisecond". It is
      // "a second connect arrives while the first is still tearing the old
      // link down" — anywhere in a window as long as the platform takes. This
      // test is kept separate from the same-turn one because THIS is the shape
      // the field capture had: a fix that only closed the tidy case would have
      // shipped the bug.
      final rig = _Rig(radio);
      await rig.ble.connect(_Rig.deviceId);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.ready, reason: 'the old link');

      radio.disconnectGate = Completer<void>();
      final first = rig.ble.connect(_Rig.deviceId);
      await rig.settle(); // call 1 is parked inside the platform disconnect
      final second = rig.ble.connect(_Rig.deviceId); // …seconds later
      await rig.settle();
      expect(radio.discoverCalls, 1, reason: 'still only the old link\'s');

      radio.disconnectGate!.complete();
      await Future.wait<void>([first, second]);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();

      // ONE setup on the new connection, where it used to be two. Until
      // 2026-12-25 the losing call still got as far as a discovery of its own
      // here (3 in all), whose answer the epoch check threw away.
      expect(radio.discoverCalls, 2, reason: 'the old link, then the new one');
      expect(rig.countNotes('GATT dump:'), 2,
          reason: 'the old link once, then ONE completed setup — this was the '
              'field symptom, and it is the assertion that was 3 before');
      expect(radio.notifyEnables, 2);
      expect(rig.ble.currentState, BleLinkState.ready);
      final before = rig.rxEvents;
      radio.notify(_Rig.deviceId, const [0xB8, 0x09]);
      await rig.settle();
      expect(rig.rxEvents - before, 1);

      // Delta, not total: the OLD link flushed its own histogram when it was
      // torn down inside the first connect(), and that one is legitimate. What
      // this teardown may add is exactly one more.
      final histogramsBefore = rig.countNotes('keep-alive write ms:');
      radio.reportDisconnected(_Rig.deviceId);
      await rig.settle();
      expect(rig.countNotes('keep-alive write ms:') - histogramsBefore, 1,
          reason: 'one live link on the new connection, so one write counter '
              'is flushed here — it was two');
      await rig.shutdown();
    });

    test('the map holds one entry — and NOW that means one live link',
        () async {
      // Stated so the finding is not mistaken for "the class doc lied about
      // `_links`". It did not, and it still does not. What it used to get
      // wrong was the inference from it: `connectedDeviceId` reported the
      // single current link throughout, and the second link was invisible to
      // every single-connection getter the service exposes. That invisibility
      // is precisely why eighteen minutes of doubled data reached the CSV
      // before anybody noticed — and it is why map cardinality is asserted
      // here only alongside the live-link evidence above, never on its own.
      final rig = await twoInFlightConnects();
      expect(rig.ble.connectedDeviceId, _Rig.deviceId);
      expect(rig.ble.currentState, BleLinkState.ready);
      await rig.shutdown();
    });
  });

  // -------------------------------------------------------------------------
  // 2026-12-24 review — a connect attempt that has been overtaken.
  //
  // Android tries a connect three times, 600 ms apart (`connectAttemptsFor`;
  // the host running these tests is not iOS, so it takes the Android branch).
  // The loop used to check nothing between attempts: once the user had moved
  // on to another unit it kept dialling the old one — each attempt taking the
  // plugin's FIFO `"global"` mutex ahead of the new unit's discovery — and on
  // its final failure it tore its link down with `emitDisconnected: true`,
  // resetting the service-wide pacing and publishing `disconnected` over the
  // NEW unit's live link.
  //
  // What this can and cannot show: the plugin's Dart side (its mutexes, its
  // connect and disconnect) is real here, the radio is not. How long a real
  // Android attempt holds the mutex, and what the native stack does with a
  // request the Dart side has given up on, are not exercised.
  // -------------------------------------------------------------------------
  group('G3 — a superseded connect stops trying and keeps quiet', () {
    const otherUnit = 'unit-out-of-range';

    test('a newer connect ends the old retry loop: no further attempt, and no '
        '`disconnected` over the new link', () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      radio.failConnect.add(otherUnit);
      final hold = radio.connectHold[otherUnit] = Completer<void>();

      // The unit that is not answering: attempt 1 is on the air.
      final first = rig.ble.connect(otherUnit);
      await rig.settle();
      expect(radio.connectRequests, [otherUnit]);

      // The user gives up on it and taps the unit on the desk. Its connect
      // parks in `disconnect()` behind the attempt that is holding the mutex.
      final second = rig.ble.connect(_Rig.deviceId);
      await rig.settle();
      hold.complete(); // attempt 1 fails; the old loop goes to sleep for 600 ms
      await second;
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.ready);
      expect(rig.ble.connectedDeviceId, _Rig.deviceId);

      // The new link is in the iOS background regime — service-wide state
      // that only ITS teardown may switch off.
      rig.ble.setNotifyDrivenKeepAlive(true);
      final mark = states.length;

      await expectLater(
          first,
          throwsA(isA<FlutterBluePlusException>().having(
              (e) => e.code, 'code', FbpErrorCode.connectionCanceled.index)),
          reason: 'withdrawn, not failed: the classifier files no error');
      await rig.settle();

      expect(radio.connectRequests.where((id) => id == otherUnit), hasLength(1),
          reason: 'attempts 2 and 3 would have queued on the plugin mutex '
              'ahead of the new unit');
      expect(states.sublist(mark), isNot(contains(BleLinkState.disconnected)),
          reason: 'the old loop\'s failure is not the new link ending');
      expect(rig.ble.currentState, BleLinkState.ready);
      expect(rig.ble.notifyDrivenKeepAlive, isTrue,
          reason: 'the pacing belongs to the link that is up');
      expect(
          ConnectionController.connectFailureError(
              adapter: BluetoothAdapterState.on,
              isIOS: false,
              error: BleService.supersededConnectError()),
          isNull,
          reason: 'what the controller makes of it: nothing to show');

      // And the survivor still works, which "nothing happened" cannot show.
      final before = rig.rxEvents;
      radio.notify(_Rig.deviceId, const [0xB8, 0x0A]);
      await rig.settle();
      expect(rig.rxEvents - before, 1);
      await statesSub.cancel();
      await rig.shutdown();
    });

    test('a disconnect() between attempts withdraws the connect too', () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      radio.failConnect.add(otherUnit);
      final hold = radio.connectHold[otherUnit] = Completer<void>();

      final attempt = rig.ble.connect(otherUnit);
      await rig.settle();
      hold.complete();
      await rig.settle(); // attempt 1 has failed; the loop is asleep
      await rig.ble.disconnect();

      await expectLater(
          attempt,
          throwsA(isA<FlutterBluePlusException>().having(
              (e) => e.code, 'code', FbpErrorCode.connectionCanceled.index)));
      await rig.settle();
      expect(radio.connectRequests, [otherUnit],
          reason: 'the user said stop; the loop used to dial twice more');
      expect(states.where((s) => s == BleLinkState.disconnected), hasLength(1),
          reason: 'one drop, published once, by disconnect() itself');
      await statesSub.cancel();
      await rig.shutdown();
    });

    test('control — a genuine failure with nobody overtaking it is unchanged',
        () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      radio.failConnect.add(otherUnit);

      await expectLater(
          rig.ble.connect(otherUnit),
          throwsA(isA<FlutterBluePlusException>().having(
              (e) => e.code, 'code', _FakeRadio.failedConnectCode)),
          reason: 'the last attempt\'s own error, as before');
      await rig.settle(); // the state stream delivers asynchronously
      expect(radio.connectRequests, [otherUnit, otherUnit, otherUnit],
          reason: 'all three Android attempts');
      expect(states.last, BleLinkState.disconnected,
          reason: 'the failure still ends the link where everyone can see it');
      expect(rig.ble.currentState, BleLinkState.disconnected);
      await statesSub.cancel();
      await rig.shutdown();
    });

    test('a teardown that lands after its link was replaced publishes nothing',
        () async {
      // The `_teardown` half of the fix, on its own. Two taps while an old link
      // is still being released: both connects read the SAME current link and
      // both tear it down. The second teardown used to resume after the first
      // connect had installed its own link, and to publish `disconnected` over
      // it while it was `connecting`. (Since 2026-12-25 the first connect gives
      // way instead of installing one.)
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      await rig.ble.connect('unit-old');
      radio.reportConnected('unit-old');
      await rig.settle();

      radio.disconnectGate = Completer<void>();
      final b = rig.ble.connect('unit-b');
      await rig.settle();
      final c = rig.ble.connect(_Rig.deviceId);
      await rig.settle();
      final mark = states.length;
      radio.disconnectGate!.complete();
      await Future.wait<void>([b, c]);
      await rig.settle();

      expect(states.sublist(mark),
          [BleLinkState.disconnected, BleLinkState.connecting],
          reason: 'the old link ends once; nothing ends the link after it');
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.ready);
      expect(rig.ble.connectedDeviceId, _Rig.deviceId);
      await statesSub.cancel();
      radio.reportDisconnected('unit-old');
      await rig.shutdown();
    });

    // 2026-12-25. Both used to be asked for, and the phone was never told that
    // the first was not wanted any more: the app could not end that link, or
    // even see it, until it was closed.
    for (final linked in [true, false]) {
      test('two units tapped one after the other: the first is never asked for '
          '(${linked ? 'while a link is being let go' : 'with no link before'})',
          () async {
        final rig = _Rig(radio);
        if (linked) {
          await rig.ble.connect('unit-old');
          radio.reportConnected('unit-old');
          await rig.settle();
          radio.connectRequests.clear();
          radio.disconnectGate = Completer<void>();
        }
        final states = <BleLinkState>[];
        final statesSub = rig.ble.linkState.listen(states.add);
        final first = rig.ble.connect('unit-b');
        final second = rig.ble.connect(_Rig.deviceId);
        if (linked) {
          await rig.settle();
          expect(radio.connectRequests, isEmpty);
          radio.disconnectGate!.complete();
        }
        await first; // ends like one that was refused: nothing went wrong
        await second;
        await rig.settle();
        expect(radio.connectRequests, [_Rig.deviceId]);
        expect(states.where((s) => s == BleLinkState.connecting), hasLength(1),
            reason: 'the screen is told of one connect');
        radio.reportConnected(_Rig.deviceId);
        await rig.settle();
        expect(rig.ble.currentState, BleLinkState.ready);
        expect(rig.ble.connectedDeviceId, _Rig.deviceId);
        await statesSub.cancel();
        if (linked) radio.reportDisconnected('unit-old');
        await rig.shutdown();
      });
    }

    test('a disconnect() on top of a tap: the unit is never asked for',
        () async {
      final rig = _Rig(radio);
      final attempt = rig.ble.connect(_Rig.deviceId);
      await rig.ble.disconnect();
      await attempt;
      await rig.settle();
      expect(radio.connectRequests, isEmpty);
      expect(rig.ble.currentState, BleLinkState.disconnected);
      expect(rig.ble.connectedDeviceId, isNull);

      // And the next one is a connect like any other.
      await rig.ble.connect(_Rig.deviceId);
      expect(radio.connectRequests, [_Rig.deviceId]);
      await rig.shutdown();
    });
  });

  // -------------------------------------------------------------------------
  // G4 — 2026-12-24 review (BLE-02). `disconnect()` on a link that is not yet
  // `ready` cancels instead of queueing behind the plugin's `"global"` mutex.
  //
  // The platform's `disconnect` request carries only the remote id, so the
  // `queue` argument is observed by what it DOES: each test holds `"global"`
  // the way the field does (an attempt on the air, a discovery that has not
  // answered, a write in flight) and asks whether the request reaches the
  // platform while it is held.
  // -------------------------------------------------------------------------
  group('G4 — disconnect() before ready does not queue', () {
    const otherUnit = 'unit-out-of-range';

    test('a link still CONNECTING: the cancel reaches the platform at once, and '
        'the attempt is withdrawn', () async {
      final rig = _Rig(radio);
      radio.connectPending.add(otherUnit);

      final attempt = rig.ble.connect(otherUnit);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.connecting);
      final before = radio.disconnectCalls;

      final done = rig.ble.disconnect();
      await rig.settle();
      expect(radio.disconnectCalls, before + 1,
          reason: 'queue: false — the cancel does not wait for the attempt '
              'holding the plugin mutex to time out');
      await done;
      expect(rig.ble.currentState, BleLinkState.disconnected);
      await expectLater(
          attempt,
          throwsA(isA<FlutterBluePlusException>().having(
              (e) => e.code, 'code', FbpErrorCode.connectionCanceled.index)),
          reason: 'withdrawn by us, so the controller files no error');
      expect(radio.connectRequests, [otherUnit],
          reason: 'and the retry loop does not dial again');
      await rig.shutdown();
    });

    test('switching units while one is still connecting cancels it the same '
        'way', () async {
      // The `await disconnect()` at the top of `connect()`.
      final rig = _Rig(radio);
      radio.connectPending.add(otherUnit);
      final attempt = rig.ble.connect(otherUnit);
      await rig.settle();
      final before = radio.disconnectCalls;

      final second = rig.ble.connect(_Rig.deviceId);
      await rig.settle();
      expect(radio.disconnectCalls, before + 1);
      await second;
      await expectLater(
          attempt,
          throwsA(isA<FlutterBluePlusException>().having(
              (e) => e.code, 'code', FbpErrorCode.connectionCanceled.index)));
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.ready);
      expect(rig.ble.connectedDeviceId, _Rig.deviceId);
      await rig.shutdown();
    });

    test('CONNECTED but still setting up: the cancel skips the discovery that '
        'holds the mutex', () async {
      final rig = _Rig(radio);
      radio.discoverReplyGate = Completer<void>();
      await rig.ble.connect(_Rig.deviceId);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(radio.discoverCalls, 1, reason: 'discovery is on the air');
      expect(rig.ble.currentState, BleLinkState.connected);
      final before = radio.disconnectCalls;

      final done = rig.ble.disconnect();
      await rig.settle();
      expect(radio.disconnectCalls, before + 1,
          reason: 'queue: false — not behind the unanswered discovery');
      await done;
      expect(rig.ble.currentState, BleLinkState.disconnected);

      radio.discoverReplyGate!.complete();
      await rig.settle();
      expect(rig.countNotes('GATT dump:'), 0,
          reason: 'the abandoned setup stays abandoned');
      await rig.shutdown();
    });

    test('control — READY: the disconnect still queues behind a write in '
        'flight, as before', () async {
      final rig = _Rig(radio);
      await rig.ble.connect(_Rig.deviceId);
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.ready);

      final gate = radio.writeReplyGate = Completer<void>();
      // Wait for the next keep-alive to be on the air, holding `"global"`.
      for (var i = 0; i < 40 && radio.gatedWrites == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(radio.gatedWrites, greaterThan(0), reason: 'a write is in flight');
      final before = radio.disconnectCalls;

      final done = rig.ble.disconnect();
      await rig.settle();
      expect(radio.disconnectCalls, before,
          reason: 'queue: true — it waits for the write, exactly as before');
      radio.writeReplyGate = null;
      gate.complete();
      await done;
      expect(radio.disconnectCalls, before + 1);
      expect(rig.ble.currentState, BleLinkState.disconnected);
      await rig.shutdown();
    });
  });

  // -------------------------------------------------------------------------
  // G5 — 2026-12-24 review (BLE-07). The rest of `BleService.connect` against
  // the platform: a retry that gets through, a loop that fails every attempt,
  // an attempt that times out, and the `autoConnect: true` path.
  //
  // The host running these tests is not iOS, so the Android branch is the one
  // under test: three attempts, 600 ms apart. That pause is the service's own
  // timer and is waited out for real, as G3's control test already does.
  // Nothing here waits on a clock of its own: "attempt n is on the air" is the
  // fake's [_FakeRadio.connectRequested] event.
  // -------------------------------------------------------------------------
  group('G5 — the connect paths: retry, failure, timeout, autoConnect', () {
    const otherUnit = 'unit-out-of-range';
    const autoUnit = 'unit-auto-connect';

    /// The link-state broadcasts from the moment the attempt starts.
    List<BleLinkState> sinceConnecting(List<BleLinkState> states) =>
        states.sublist(states.indexOf(BleLinkState.connecting));

    test('attempt 1 fails, attempt 2 gets through: the link survives the '
        'failure and comes up', () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      radio.failFirstConnects[_Rig.deviceId] = 1;

      await rig.ble.connect(_Rig.deviceId); // completes: the retry succeeded
      expect(radio.connectRequests, [_Rig.deviceId, _Rig.deviceId],
          reason: 'one failure, one retry that got through, nothing more');
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();

      expect(rig.ble.currentState, BleLinkState.ready,
          reason: 'the link built before attempt 1 is the one that comes up: '
              'its connection-state subscription outlived the failure');
      expect(sinceConnecting(states),
          [BleLinkState.connecting, BleLinkState.connected, BleLinkState.ready],
          reason: 'the failed attempt is not broadcast as the link ending');
      expect(rig.countNotes('GATT dump:'), 1);
      final before = rig.rxEvents;
      radio.notify(_Rig.deviceId, const [0xB8, 0x0B]);
      await rig.settle();
      expect(rig.rxEvents - before, 1);
      await statesSub.cancel();
      await rig.shutdown();
    });

    test('every attempt fails: the link stays up through the loop, is torn '
        'down once at the end, and the last attempt\'s own error comes out',
        () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      radio.failConnect.add(otherUnit);
      final hold1 = radio.connectHold[otherUnit] = Completer<void>();

      final attempt = rig.ble.connect(otherUnit);
      Object? thrown;
      final ended = attempt.then<void>((_) {}, onError: (Object e) {
        thrown = e;
      });
      await rig.settle();
      expect(radio.connectRequests, [otherUnit]);

      // Attempt 2 will park on a hold of its own, which is how the middle of
      // the loop is made observable.
      final hold2 = radio.connectHold[otherUnit] = Completer<void>();
      final second = radio.connectRequested.first;
      hold1.complete(); // attempt 1 fails
      // …and attempt 2 is on the air — or, if the loop gave up early, the
      // connect has ended and the assertions below say so.
      await Future.any<void>([second, ended]);
      await rig.settle();
      expect(radio.connectRequests, [otherUnit, otherUnit]);
      expect(rig.ble.currentState, BleLinkState.connecting,
          reason: 'a failure the loop will retry does not end the link');
      expect(states, isNot(contains(BleLinkState.disconnected)));
      expect(thrown, isNull);

      radio.connectHold.remove(otherUnit);
      hold2.complete(); // attempts 2 and 3 fail
      await expectLater(
          attempt,
          throwsA(isA<FlutterBluePlusException>()
              .having((e) => e.code, 'code', _FakeRadio.failedConnectCode)
              .having((e) => e.description, 'description',
                  'GATT_ERROR attempt 3')),
          reason: 'the platform\'s own error from the LAST attempt, not '
              'wrapped and not attempt 1\'s');
      await rig.settle();
      expect(radio.connectRequests, [otherUnit, otherUnit, otherUnit]);
      expect(sinceConnecting(states),
          [BleLinkState.connecting, BleLinkState.disconnected],
          reason: 'one `disconnected`, after the last attempt');
      expect(rig.ble.currentState, BleLinkState.disconnected);
      expect(rig.ble.connectedDeviceId, isNull);

      // Torn down for real: a late `connected` from the radio reaches no
      // subscription and starts no setup.
      radio.reportConnected(otherUnit);
      await rig.settle();
      expect(radio.discoverCalls, 0);
      expect(rig.ble.currentState, BleLinkState.disconnected);
      expect(
          ConnectionController.connectFailureError(
              adapter: BluetoothAdapterState.on,
              isIOS: false,
              error: thrown),
          'connect_failed');
      await statesSub.cancel();
      radio.reportDisconnected(otherUnit);
      await rig.shutdown();
    });

    test('an attempt that times out: the timeout given is the one used, every '
        'attempt is withdrawn, and the caller hears a timeout', () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      radio.connectSilent.add(otherUnit);

      // Zero seconds, so the plugin's own timer fires at once. Were the
      // argument ignored, each attempt would wait out the 20 s Android
      // default and this test would time out instead.
      Object? thrown;
      try {
        await rig.ble.connect(otherUnit, timeout: Duration.zero);
      } catch (e) {
        thrown = e;
      }
      expect(
          thrown,
          isA<FlutterBluePlusException>()
              .having((e) => e.code, 'code', FbpErrorCode.timeout.index));
      await rig.settle();
      expect(radio.connectRequests, [otherUnit, otherUnit, otherUnit],
          reason: 'a timeout is retried like any other failure');
      expect(radio.disconnectCalls, greaterThanOrEqualTo(3),
          reason: 'the plugin cancels each timed-out attempt with the '
              'platform before the next one');
      expect(sinceConnecting(states),
          [BleLinkState.connecting, BleLinkState.disconnected]);
      expect(rig.ble.currentState, BleLinkState.disconnected);
      expect(
          ConnectionController.connectFailureError(
              adapter: BluetoothAdapterState.on,
              isIOS: false,
              error: thrown),
          'device_unreachable',
          reason: 'what the controller makes of it');
      await statesSub.cancel();
      await rig.shutdown();
    });

    test('autoConnect: one request, flagged, and no wait for the outcome; the '
        'radio\'s `connected` brings the link up', () async {
      final rig = _Rig(radio);
      await rig.ble.connect(autoUnit, autoConnect: true);
      expect(radio.connectRequests, [autoUnit]);
      expect(radio.connectAutoFlags, [true]);
      expect(rig.ble.currentState, BleLinkState.connecting,
          reason: 'the OS holds the pending connection');
      radio.reportConnected(autoUnit);
      await rig.settle();
      expect(rig.ble.currentState, BleLinkState.ready);
      expect(rig.ble.connectedDeviceId, autoUnit);
      await rig.ble.disconnect(); // also takes it off the plugin's list
      radio.reportDisconnected(autoUnit);
      await rig.shutdown();
    });

    test('autoConnect that fails: no retry loop, the link is torn down once, '
        'and the platform\'s error is rethrown as it is', () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      final refusal = PlatformException(code: 'connect', message: 'refused');
      radio.connectThrows[autoUnit] = refusal;

      Object? thrown;
      try {
        await rig.ble.connect(autoUnit, autoConnect: true);
      } catch (e) {
        thrown = e;
      }
      expect(thrown, same(refusal));
      await rig.settle();
      expect(radio.connectRequests, [autoUnit],
          reason: 'the OS owns the retrying on this path; the app does not');
      expect(sinceConnecting(states),
          [BleLinkState.connecting, BleLinkState.disconnected]);
      expect(rig.ble.currentState, BleLinkState.disconnected);
      radio.reportConnected(autoUnit);
      await rig.settle();
      expect(radio.discoverCalls, 0, reason: 'nothing is listening any more');
      await statesSub.cancel();
      // The plugin remembered the unit for its own auto-reconnect; clear that
      // so no later event in this file re-dials it.
      await BluetoothDevice.fromId(autoUnit).disconnect();
      radio.reportDisconnected(autoUnit);
      await rig.shutdown();
    });

    test('autoConnect that fails after a newer connect took over: withdrawn, '
        'and the new link comes up undisturbed', () async {
      final rig = _Rig(radio);
      final states = <BleLinkState>[];
      final statesSub = rig.ble.linkState.listen(states.add);
      radio.connectThrows[autoUnit] =
          PlatformException(code: 'connect', message: 'refused');
      final hold = radio.connectHold[autoUnit] = Completer<void>();

      final first = rig.ble.connect(autoUnit, autoConnect: true);
      await rig.settle();
      final second = rig.ble.connect(_Rig.deviceId);
      await rig.settle();
      hold.complete();
      await expectLater(
          first,
          throwsA(isA<FlutterBluePlusException>().having(
              (e) => e.code, 'code', FbpErrorCode.connectionCanceled.index)),
          reason: 'withdrawn, not failed: the classifier files no error');
      await second;
      radio.reportConnected(_Rig.deviceId);
      await rig.settle();
      expect(states.sublist(states.lastIndexOf(BleLinkState.connecting)),
          [BleLinkState.connecting, BleLinkState.connected, BleLinkState.ready],
          reason: 'nothing ends the new link once it has started');
      expect(rig.ble.currentState, BleLinkState.ready);
      expect(rig.ble.connectedDeviceId, _Rig.deviceId);
      await statesSub.cancel();
      await BluetoothDevice.fromId(autoUnit).disconnect();
      await rig.shutdown();
    });
  });
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
