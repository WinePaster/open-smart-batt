// A ConnectionController on a scripted transport, in fake time.
//
// For tests that pin what the controller does AND in what order: every log
// line, transport call, saved-record write and notify is appended to one list
// ([ConnectionRig.events]) as it happens. No database, no widgets, no waiting
// for a real clock.
//
// The transport does only what a test tells it to. In particular it emits no
// link state of its own on connect or disconnect; the tests that need a state
// send it with [ConnectionRig.link].
//
// Used by failure_bookkeeping_test.dart and link_identity_test.dart (design
// 0118, steps C1 and C2), take_back_test.dart, radio_off_test.dart,
// kept_links_test.dart, last_request_wins_test.dart and idle_target_test.dart.
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show
        BluetoothAdapterState,
        ErrorPlatform,
        FbpErrorCode,
        FlutterBluePlusException;

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/platform/monitor_service.dart';
import 'package:open_smart_batt/state/state.dart';

/// The connect ran out of time with nothing on the other end. The controller
/// files it as `device_unreachable`.
final timedOut = FlutterBluePlusException(
    ErrorPlatform.fbp, 'connect', FbpErrorCode.timeout.index, 'Timed out');

/// A failure the platform reported and the plugin passed on. Filed as
/// `connect_failed` on a test host.
final gattError = FlutterBluePlusException(
    ErrorPlatform.android, 'connect', 133, 'GATT_ERROR');

/// Runs [body] against a fresh [ConnectionRig], in fake time, with [saved] on
/// the phone. [remembersHandOff] adds the row a hand-off to iOS is remembered
/// in ([ConnectionRig.row]); its writes and deletes are then events too.
void withRig(void Function(ConnectionRig rig) body,
    {List<SavedDevice> saved = const <SavedDevice>[],
    bool remembersHandOff = false}) {
  fakeAsync((async) {
    final rig = ConnectionRig._(async, saved, remembersHandOff);
    body(rig);
    rig._dispose();
  });
}

class ConnectionRig {
  ConnectionRig._(this.async, List<SavedDevice> saved, bool remembersHandOff) {
    ble = ScriptedBle(events.add);
    records = ScriptedDeviceRepo(events.add, saved);
    settings = SettingsController(_StubSettingsRepo());
    final devices = DeviceController(records);
    unawaited(devices.load());
    settle();
    conn = ConnectionController(ble,
        settings: settings,
        devices: devices,
        logs: _LogSink(events.add),
        monitor: _service,
        autoConnectArm: remembersHandOff ? row : null);
    conn.addListener(() {
      events.add('notify');
      onNotify?.call();
    });
  }

  final FakeAsync async;
  late final ScriptedBle ble;
  late final ScriptedDeviceRepo records;
  late final SettingsController settings;
  late final ConnectionController conn;
  late final row = ScriptedArmRepo(events.add);
  late final _service = _ForegroundService(events.add);

  /// Everything that happened, oldest first: `notify`, `ble: …`, `record: …`,
  /// `service: …`, and every diagnostic line with the unit it was filed under,
  /// as `<text> @<unit>`.
  final List<String> events = <String>[];

  /// Called at every notify, for what a listener can read at that moment.
  void Function()? onNotify;

  /// Lets everything that is due now run. Moves no clock.
  void settle() => async.flushMicrotasks();

  /// The events [body] caused.
  List<String> during(void Function() body) {
    final from = events.length;
    body();
    settle();
    return events.sublist(from);
  }

  /// What [read] answers at each notify [body] caused.
  List<T> atEachNotify<T>(T Function() read, void Function() body) {
    final seen = <T>[];
    onNotify = () => seen.add(read());
    body();
    settle();
    onNotify = null;
    return seen;
  }

  /// A connect that returns, or fails with [error].
  void connect(String id,
      {String? requestedId, String? autoTrigger, Object? error}) {
    ble.connectError = error;
    unawaited(conn
        .connect(id, requestedId: requestedId, autoTrigger: autoTrigger)
        .catchError((Object _) {}));
    settle();
    ble.connectError = null;
  }

  /// The transport reports [states], one after the other.
  void link(List<BleLinkState> states) {
    for (final s in states) {
      ble.emitLink(s);
      settle();
    }
  }

  /// [rounds] links that came up, said nothing and went away by themselves.
  void silent([int rounds = 1]) {
    for (var i = 0; i < rounds; i++) {
      link(const [
        BleLinkState.connecting,
        BleLinkState.connected,
        BleLinkState.disconnected,
      ]);
    }
  }

  /// A frame arrives off [from]'s link; null is a frame that does not say.
  void frame({String? from, String? mac, int? deviceType}) {
    ble.emitTelemetry(TelemetrySample(
        timestamp: DateTime.utc(2026),
        deviceId: from,
        mac: mac,
        deviceType: deviceType));
    settle();
  }

  /// A scan reports [ids].
  void scanSees(List<String> ids) {
    ble.emitScan([
      for (final id in ids) DiscoveredDevice(id: id, name: 'RCE-X', rssi: -50),
    ]);
    settle();
  }

  /// A scan the user asked for: it starts, or fails with [error].
  void startScan({Object? error}) {
    ble.scanError = error;
    unawaited(conn.startScan());
    settle();
    ble.scanError = null;
  }

  /// This launch finds the row of a hand-off made [ago] by a process iOS has
  /// ended since, the way `AppServices.create` hands it over.
  void launchedWaitingFor(String id,
      {Duration ago = const Duration(minutes: 10)}) {
    final arm =
        AutoConnectArm(deviceId: id, armedAt: clock.now().subtract(ago));
    row.kept = arm;
    conn.restoreArm(arm);
    settle();
  }

  /// The app changes state, as `app.dart` reports it.
  void app(String state) {
    conn.logAppLifecycle(state);
    settle();
  }

  void adapter(BluetoothAdapterState s) {
    ble.emitAdapter(s);
    settle();
  }

  void setAutoReconnect(bool on) {
    unawaited(settings.setAutoReconnect(on));
    settle();
  }

  /// The user taps "stop" on the notification of the foreground service.
  void stopsMonitoring() {
    _service._stopRequested.add(null);
    settle();
  }

  /// The app closes its controller. Done for every test when it ends.
  void close() {
    if (_closed) return;
    _closed = true;
    onNotify = null;
    conn.dispose();
  }

  bool _closed = false;

  void _dispose() {
    close();
    unawaited(ble.dispose());
    settle();
  }
}

class ScriptedBle extends BleService {
  ScriptedBle(this._note);

  final void Function(String) _note;
  final _link = StreamController<BleLinkState>.broadcast();
  final _scan = StreamController<List<DiscoveredDevice>>.broadcast();
  final _adapter = StreamController<BluetoothAdapterState>.broadcast();
  final _telemetry = StreamController<TelemetrySample>.broadcast();

  /// The unit whose handle the transport holds: [connectedDeviceId].
  String? held;

  /// What [ensurePermissions] answers, once [permissionGate] is open.
  bool permission = true;
  Completer<void>? permissionGate;

  /// While set, [connect] answers when it completes, or with its error.
  Completer<void>? connectGate;

  /// Thrown by [ensurePermissions], [connect], [disconnect] and [startScan]
  /// while set.
  Object? permissionError;
  Object? connectError;
  Object? disconnectError;
  Object? scanError;

  /// The links the phone holds although nothing here asked for them.
  final kept = <String>{};
  final _keptOut = StreamController<void>.broadcast();

  /// How often the controller took back what the phone had been asked to do by
  /// itself. Not an event: it happens after every drop nobody retries.
  int withdrawals = 0;

  void emitLink(BleLinkState s) => _link.add(s);
  void emitScan(List<DiscoveredDevice> r) => _scan.add(r);
  void emitAdapter(BluetoothAdapterState s) => _adapter.add(s);
  void emitTelemetry(TelemetrySample s) => _telemetry.add(s);

  /// iOS brings [id] back, which it was still waiting for.
  void bringsBack(String id) {
    kept.add(id);
    _keptOut.add(null);
  }

  @override
  Stream<BleLinkState> get linkState => _link.stream;
  @override
  Stream<List<DiscoveredDevice>> get scanResults => _scan.stream;
  @override
  Stream<BluetoothAdapterState> get adapterState => _adapter.stream;
  @override
  Stream<TelemetrySample> get telemetry => _telemetry.stream;
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  Stream<String> get diagnostics => const Stream<String>.empty();
  @override
  bool get isScanning => false;
  @override
  String? get connectedDeviceId => held;

  @override
  Future<bool> ensurePermissions() async {
    await permissionGate?.future;
    final e = permissionError;
    if (e != null) throw e;
    return permission;
  }

  @override
  Future<void> connect(String deviceId,
      {Duration? timeout, bool autoConnect = false}) async {
    _note('ble: connect $deviceId${autoConnect ? ' (auto)' : ''}');
    kept.remove(deviceId);
    final gate = connectGate;
    if (gate != null) await gate.future;
    final e = connectError;
    if (e != null) throw e;
  }

  @override
  Future<void> disconnect() async {
    _note('ble: disconnect');
    final e = disconnectError;
    if (e != null) throw e;
  }

  @override
  Future<void> withdrawAutoConnect() async => withdrawals++;

  @override
  List<String> get keptLinks => [...kept];
  @override
  Stream<void> get onKeptLink => _keptOut.stream;
  @override
  Future<void> dropKeptLink(String id) async {
    _note('ble: let go of $id');
    kept.remove(id);
  }

  @override
  Future<void> startScan(
      {Duration timeout = const Duration(seconds: 15)}) async {
    final e = scanError;
    if (e != null) throw e;
  }

  @override
  Future<void> stopScan() async {}

  @override
  Future<void> dispose() async {
    await _link.close();
    await _scan.close();
    await _adapter.close();
    await _telemetry.close();
    await _keptOut.close();
    await super.dispose();
  }
}

/// Saved records in memory. Writes are noted, and [rebind] does what the real
/// one does to the id.
class ScriptedDeviceRepo implements DeviceRepo {
  ScriptedDeviceRepo(this._note, List<SavedDevice> saved)
      : _saved = List.of(saved);

  final void Function(String) _note;
  List<SavedDevice> _saved;

  /// Makes [rebind] answer that it moved nothing.
  bool refuseRebind = false;

  @override
  Future<List<SavedDevice>> getSavedDevices() async => List.of(_saved);

  @override
  Future<bool> rebind(String oldId, String newId) async {
    _note('record: rebind $oldId -> $newId');
    if (refuseRebind) return false;
    _saved = [
      for (final d in _saved)
        d.id == oldId
            ? SavedDevice(id: newId, alias: d.alias, name: d.name, mac: d.mac)
            : d,
    ];
    return true;
  }

  @override
  Future<int> touch(String id,
      {DateTime? lastSeen, double? lastValue, int? lastSoc}) async {
    _note('record: last seen $id');
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The `autoconnect_arm` table's one row.
class ScriptedArmRepo implements AutoConnectArmRepo {
  ScriptedArmRepo(this._note);

  final void Function(String) _note;
  AutoConnectArm? kept;

  @override
  Future<void> write(AutoConnectArm arm) async {
    kept = arm;
    _note('row: write ${arm.deviceId}');
  }

  @override
  Future<void> clear() async {
    kept = null;
    _note('row: clear');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Android's: it stays up through a reconnect.
class _ForegroundService implements MonitorService {
  _ForegroundService(this._note);

  final void Function(String) _note;
  final _stopRequested = StreamController<void>.broadcast();

  @override
  bool get holdsThroughReconnect => true;
  @override
  bool get pacesKeepAliveInBackground => false;
  @override
  Stream<void> get onStopRequested => _stopRequested.stream;

  @override
  Future<void> start(MonitorNotification notification) async =>
      _note('service: start');
  @override
  Future<void> update(MonitorNotification notification) async {}
  @override
  Future<void> stop() async => _note('service: stop');
  @override
  void dispose() => unawaited(_stopRequested.close());
}

class _LogSink implements LogRepo {
  _LogSink(this._note);

  final void Function(String) _note;

  @override
  Future<int> insertLog(LogEntry entry, {int? maxBytes}) async {
    _note('${entry.note} @${entry.deviceId}');
    return 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubSettingsRepo implements SettingsRepo {
  @override
  Future<AppSettings> loadSettings() async => AppSettings.defaults;

  @override
  Future<void> saveSettings(AppSettings settings) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
