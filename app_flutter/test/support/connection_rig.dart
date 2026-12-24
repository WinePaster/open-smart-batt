// A ConnectionController on a scripted transport, in fake time.
//
// For tests that pin what the controller does AND in what order: every log
// line, transport call and notify is appended to one list
// ([ConnectionRig.events]) as it happens. No database, no widgets, no waiting
// for a real clock.
//
// The transport does only what a test tells it to. In particular it emits no
// link state of its own on connect or disconnect; the tests that need a state
// send it with [ConnectionRig.link].
//
// Used by failure_bookkeeping_test.dart (design 0118, step C1).
import 'dart:async';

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

/// Runs [body] against a fresh [ConnectionRig], in fake time.
void withRig(void Function(ConnectionRig rig) body) {
  fakeAsync((async) {
    final rig = ConnectionRig._(async);
    body(rig);
    rig._dispose();
  });
}

class ConnectionRig {
  ConnectionRig._(this.async) {
    ble = ScriptedBle(events.add);
    settings = SettingsController(_StubSettingsRepo());
    conn = ConnectionController(ble,
        settings: settings,
        logs: _LogSink(events.add),
        monitor: _ForegroundService(events.add));
    conn.addListener(() {
      events.add('notify');
      onNotify?.call();
    });
  }

  final FakeAsync async;
  late final ScriptedBle ble;
  late final SettingsController settings;
  late final ConnectionController conn;

  /// Everything that happened, oldest first: `notify`, `ble: …`, `service: …`,
  /// and every diagnostic line with the unit it was filed under, as
  /// `<text> @<unit>`.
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

  void adapter(BluetoothAdapterState s) {
    ble.emitAdapter(s);
    settle();
  }

  void setAutoReconnect(bool on) {
    unawaited(settings.setAutoReconnect(on));
    settle();
  }

  void _dispose() {
    onNotify = null;
    conn.dispose();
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

  /// The unit whose handle the transport holds: [connectedDeviceId].
  String? held;

  /// What [ensurePermissions] answers.
  bool permission = true;

  /// Thrown by [connect] and [startScan] while set.
  Object? connectError;
  Object? scanError;

  void emitLink(BleLinkState s) => _link.add(s);
  void emitScan(List<DiscoveredDevice> r) => _scan.add(r);
  void emitAdapter(BluetoothAdapterState s) => _adapter.add(s);

  @override
  Stream<BleLinkState> get linkState => _link.stream;
  @override
  Stream<List<DiscoveredDevice>> get scanResults => _scan.stream;
  @override
  Stream<BluetoothAdapterState> get adapterState => _adapter.stream;
  @override
  Stream<TelemetrySample> get telemetry => const Stream<TelemetrySample>.empty();
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  Stream<String> get diagnostics => const Stream<String>.empty();
  @override
  bool get isScanning => false;
  @override
  String? get connectedDeviceId => held;

  @override
  Future<bool> ensurePermissions() async => permission;

  @override
  Future<void> connect(String deviceId,
      {Duration? timeout, bool autoConnect = false}) async {
    _note('ble: connect $deviceId${autoConnect ? ' (auto)' : ''}');
    final e = connectError;
    if (e != null) throw e;
  }

  @override
  Future<void> disconnect() async => _note('ble: disconnect');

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
    await super.dispose();
  }
}

/// Android's: it stays up through a reconnect.
class _ForegroundService implements MonitorService {
  _ForegroundService(this._note);

  final void Function(String) _note;

  @override
  bool get holdsThroughReconnect => true;
  @override
  bool get pacesKeepAliveInBackground => false;
  @override
  Stream<void> get onStopRequested => const Stream<void>.empty();

  @override
  Future<void> start(MonitorNotification notification) async =>
      _note('service: start');
  @override
  Future<void> update(MonitorNotification notification) async {}
  @override
  Future<void> stop() async => _note('service: stop');
  @override
  void dispose() {}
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
