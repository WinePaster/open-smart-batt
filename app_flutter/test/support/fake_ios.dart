// The iPhone's side of Bluetooth, under the app's real [BleService] and the
// real Dart code of flutter_blue_plus.
//
// For what the phone and the plugin do by themselves: reconnect a unit the app
// asked for with `autoConnect`, and give back what a process iOS ended was
// holding. A fake [BleService] cannot show either, because both happen below it.
//
// Follows FlutterBluePlusPlugin.m of flutter_blue_plus_darwin 7.0.3; the line
// numbers are that file's. Runs in real time: the plugin's locks complete
// outside the test's zone, so fake time never reaches them.
//
// ONE instance per test file, see [install]: the plugin subscribes to the
// instance it finds first and keeps what it learnt in static fields. Give each
// test units of its own.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show FlutterBluePlus, Guid;
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';

import 'package:open_smart_batt/protocol/protocol.dart' show Gatt;

const _ms = Duration(milliseconds: 1);

final class FakeIos extends FlutterBluePlusPlatform {
  /// Put this one in the plugin's way. Once per file, before anything else.
  Future<void> install() async {
    FlutterBluePlusPlatform.instance = this;
    await FlutterBluePlus.isSupported; // makes the plugin subscribe
  }

  final _state = StreamController<BmConnectionStateResponse>.broadcast();
  final _services = StreamController<BmDiscoverServicesResult>.broadcast();
  final _received = StreamController<BmCharacteristicData>.broadcast();
  final _written = StreamController<BmCharacteristicData>.broadcast();
  final _adapter = StreamController<BmBluetoothAdapterState>.broadcast();
  final _descriptor = StreamController<BmDescriptorData>.broadcast();

  BmAdapterStateEnum radio = BmAdapterStateEnum.unknown;

  /// Units that answer.
  final inRange = <String>{};

  /// What CoreBluetooth has been asked to connect, and has not yet.
  final _pending = <String>{};

  /// The plugin's `currentlyConnectingPeripherals`. A connect restored by iOS
  /// is pending without being in here, and then nobody can cancel it.
  final _connecting = <String>{};

  /// The links the phone holds for this app.
  final connected = <String>{};

  /// The connects and disconnects the plugin was asked for, in order.
  final calls = <String>[];

  /// Turns the radio on or off. Switched off, iOS drops the links and tells
  /// nobody, so the plugin reports them (:1136, :973). It says nothing about
  /// what was only pending.
  void setRadio(BmAdapterStateEnum s) {
    radio = s;
    Timer(_ms, () => _adapter.add(BmBluetoothAdapterState(adapterState: s)));
    if (s == BmAdapterStateEnum.on) {
      _pending.toList().forEach(_answer);
      return;
    }
    for (final id in connected) {
      _report(id, up: false, code: 1573878, why: 'Bluetooth turned off');
    }
    connected.clear();
    _connecting.clear();
    if (s != BmAdapterStateEnum.unknown) _pending.clear();
  }

  /// iOS starts the app and gives back what its last process was holding
  /// (`willRestoreState`, :1091): links that are [up], and units still [waiting]
  /// to be connected, about which the app is not told.
  void restore({Set<String> up = const {}, Set<String> waiting = const {}}) {
    setRadio(BmAdapterStateEnum.unknown);
    _pending.addAll(waiting);
    inRange.addAll(up);
    up.forEach(_connect);
  }

  void comesInRange(String id) {
    inRange.add(id);
    _answer(id);
  }

  void goesOutOfRange(String id) {
    inRange.remove(id);
    if (!connected.remove(id)) return;
    _report(id, up: false, code: 6, why: 'The connection has timed out');
  }

  void _answer(String id) => Timer(const Duration(milliseconds: 20), () {
        if (radio == BmAdapterStateEnum.on &&
            _pending.contains(id) &&
            inRange.contains(id)) {
          _connect(id);
        }
      });

  void _connect(String id) {
    _pending.remove(id);
    _connecting.remove(id);
    connected.add(id);
    _report(id, up: true); // :1252
  }

  void _report(String id, {required bool up, int? code, String? why}) =>
      Timer(_ms, () {
        _state.add(BmConnectionStateResponse(
            remoteId: DeviceIdentifier(id),
            connectionState: up
                ? BmConnectionStateEnum.connected
                : BmConnectionStateEnum.disconnected,
            disconnectReasonCode: code,
            disconnectReasonString: why));
      });

  /// A call over the platform channel: there and back.
  Future<T> _call<T>(T Function() handle) =>
      Future<T>.delayed(_ms, handle).then((r) => Future<T>.delayed(_ms, () => r));

  // ---- what the plugin listens to and calls ------------------------------

  @override
  Stream<BmConnectionStateResponse> get onConnectionStateChanged =>
      _state.stream;
  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices => _services.stream;
  @override
  Stream<BmCharacteristicData> get onCharacteristicReceived => _received.stream;
  @override
  Stream<BmCharacteristicData> get onCharacteristicWritten => _written.stream;
  @override
  Stream<BmBluetoothAdapterState> get onAdapterStateChanged => _adapter.stream;
  @override
  Stream<BmDescriptorData> get onDescriptorWritten => _descriptor.stream;
  @override
  Stream<BmDescriptorData> get onDescriptorRead => _descriptor.stream;

  @override
  Future<bool> setLogLevel(BmSetLogLevelRequest request) async => true;
  @override
  Future<bool> isSupported(BmIsSupportedRequest request) async => true;
  @override
  Future<BmBluetoothAdapterState> getAdapterState(
          BmBluetoothAdapterStateRequest request) =>
      _call(() => BmBluetoothAdapterState(adapterState: radio));
  @override
  Future<bool> startScan(BmScanSettings request) => _call(() => true);
  @override
  Future<bool> stopScan(BmStopScanRequest request) => _call(() => true);
  @override
  Future<bool> setNotifyValue(BmSetNotifyValueRequest request) =>
      _call(() => false);

  @override
  Future<bool> connect(BmConnectRequest request) => _call(() {
        final id = request.remoteId.str;
        calls.add('connect $id');
        if (radio != BmAdapterStateEnum.on) {
          throw PlatformException(
              code: 'connect', message: 'bluetooth must be turned on.'); // :331
        }
        if (_connecting.contains(id)) return true; // :339
        if (connected.contains(id)) return false; // :346
        _pending.add(id); // :391
        _connecting.add(id);
        _answer(id);
        return true;
      });

  @override
  Future<bool> disconnect(BmDisconnectRequest request) => _call(() {
        final id = request.remoteId.str;
        calls.add('disconnect $id');
        if (!_connecting.remove(id) && !connected.contains(id)) {
          return false; // :417
        }
        _pending.remove(id); // :422
        connected.remove(id);
        _report(id,
            up: false, code: bmUserCanceledErrorCode, why: 'connection canceled');
        return true;
      });

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) => _call(() {
        Timer(_ms, () => _services.add(_gattTable(request.remoteId)));
        return true;
      });

  @override
  Future<bool> writeCharacteristic(BmWriteCharacteristicRequest request) =>
      _call(() {
        Timer(_ms, () {
          _written.add(BmCharacteristicData(
              remoteId: request.remoteId,
              primaryServiceUuid: request.primaryServiceUuid,
              serviceUuid: request.serviceUuid,
              characteristicUuid: request.characteristicUuid,
              instanceId: request.instanceId,
              value: request.value,
              success: true,
              errorCode: 0,
              errorString: ''));
        });
        return true;
      });
}

/// The one service and two characteristics a unit has.
BmDiscoverServicesResult _gattTable(DeviceIdentifier unit) {
  final service = Guid(Gatt.serviceUuid);
  BmBluetoothCharacteristic characteristic(String uuid,
          {bool write = false, bool notify = false}) =>
      BmBluetoothCharacteristic(
          remoteId: unit,
          primaryServiceUuid: null,
          serviceUuid: service,
          characteristicUuid: Guid(uuid),
          instanceId: 0,
          descriptors: const [],
          properties: BmCharacteristicProperties(
              broadcast: false,
              read: false,
              writeWithoutResponse: false,
              write: write,
              notify: notify,
              indicate: false,
              authenticatedSignedWrites: false,
              extendedProperties: false,
              notifyEncryptionRequired: false,
              indicateEncryptionRequired: false));
  return BmDiscoverServicesResult(
      remoteId: unit,
      services: [
        BmBluetoothService(
            remoteId: unit,
            primaryServiceUuid: null,
            serviceUuid: service,
            characteristics: [
              characteristic(Gatt.writeCharUuid, write: true),
              characteristic(Gatt.notifyCharUuid, notify: true),
            ]),
      ],
      success: true,
      errorCode: 0,
      errorString: '');
}

/// Waits until [done], for at most two seconds. Answers whether it came.
Future<bool> comes(bool Function() done) async {
  for (var i = 0; i < 400; i++) {
    if (done()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return done();
}

/// Long enough for anything the phone is still going to do by itself.
Future<void> quiet() => Future<void>.delayed(const Duration(milliseconds: 150));
