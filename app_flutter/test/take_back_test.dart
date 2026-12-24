// An iPhone link that comes back after iOS has ended the app (design 0060).
//
// When a unit goes out of range, the app hands the reconnect over to iOS and
// leaves a row in the database (autoconnect_arm_persistence_test.dart). If iOS
// then ends the app, the next launch finds the row and asks for the unit again:
// the take-back. Until 2026-12-24 it asked before iOS had said the radio was
// on, was refused every time but one, and never asked again. The one that got
// through was not checked: whichever unit answered was taken for the saved one.
//
// This file pins the take-back on a scripted transport. What it does to the
// other links of a phone that watches several units is in
// multi_link_controller_test.dart, and what another unit's page does meanwhile
// in detail_auto_connect_test.dart.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:open_smart_batt/app/app.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

import 'support/connection_rig.dart';
import 'support/db_settle.dart';

const _macA = 'AA:AA:AA:AA:AA:01';
const _macX = 'CC:CC:CC:CC:CC:03';

/// What a take-back is given while the app is on screen.
const _window = ConnectionController.coldReconcileGrace;
const _moment = Duration(milliseconds: 1);

SavedDevice _record(String id,
        {String? mac, ProductClass productClass = ProductClass.unknown}) =>
    SavedDevice(
        id: id, alias: id, name: 'RCE-X', mac: mac, productClass: productClass);

final _a = shortDeviceHash('A');
final _asks = [
  'restore: adopting $_a — re-registering the pending connect the previous '
      'process left behind @null',
  'ble: connect A (auto)',
];

/// A launch that finds a row for A, with A saved on the phone.
void _launch(void Function(ConnectionRig rig) body) =>
    withRig(remembersHandOff: true, saved: [_record('A', mac: _macA)], (rig) {
      rig.launchedWaitingFor('A');
      body(rig);
    });

extension on ConnectionRig {
  Iterable<String> get asked => events.where((e) => e.startsWith('ble: conn'));
  int get cancels => events.where((e) => e == 'ble: disconnect').length;

  /// Lines that start with [prefix], without the unit they are filed under.
  List<String> lines(String prefix) => [
        for (final e in events)
          if (e.startsWith(prefix)) e.substring(0, e.lastIndexOf(' @')),
      ];

  void radioOn() => adapter(BluetoothAdapterState.on);

  void waiting() {
    ble.held = 'A';
    link(const [BleLinkState.connecting]);
  }

  void comesUp() {
    ble.held = 'A';
    link(const [
      BleLinkState.connecting,
      BleLinkState.connected,
      BleLinkState.ready,
    ]);
  }

  void expectNotWaiting() {
    expect(conn.takingBackId, isNull);
    expect(conn.lastErrorUnattributed, isNull, reason: 'nobody asked for it');
    expect(row.kept, isNull, reason: 'or the next launch would ask again');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('asks iOS for the unit', () {
    test('when the radio comes on, not before', () {
      withRig(remembersHandOff: true, (rig) {
        expect(rig.during(() => rig.launchedWaitingFor('A')), [
          'restore: $_a waits for the radio (adapter=unknown) @null',
        ]);
        expect(rig.conn.connectedDeviceId, 'A', reason: 'the target at once');
        expect(rig.conn.isBusy, isFalse, reason: 'nothing is running yet');

        expect(rig.during(rig.radioOn), [..._asks, 'notify'],
            reason: 'before the listeners: one of them starts a scan now, and '
                'a connect stops a scan that is running');
      });
    });

    test('at once when the radio is already on', () {
      withRig(remembersHandOff: true, (rig) {
        rig.radioOn();
        expect(rig.during(() => rig.launchedWaitingFor('A')), _asks);
      });
    });

    test('through the states iOS goes through first', () {
      _launch((rig) {
        rig.adapter(BluetoothAdapterState.unavailable);
        rig.adapter(BluetoothAdapterState.turningOn);
        expect(rig.asked, isEmpty);
        rig.radioOn();
        expect(rig.asked, ['ble: connect A (auto)']);
      });
    });

    test('once: the plugin itself asks again after the radio was off', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.adapter(BluetoothAdapterState.off);
        rig.radioOn();
        expect(rig.asked, ['ble: connect A (auto)']);
      });
    });

    test('again when it was refused because the radio had gone off', () {
      _launch((rig) {
        rig.app('paused'); // on screen the window would end it
        final gate = rig.ble.connectGate = Completer<void>();
        rig.radioOn();
        rig.link(const [BleLinkState.connecting]);
        rig.adapter(BluetoothAdapterState.off);
        rig.ble.connectGate = null;
        gate.completeError(StateError('bluetooth must be turned on.'));
        rig.link(const [BleLinkState.disconnected]);
        rig.async.elapse(_window * 2);
        expect(rig.lines('restore: adopting $_a failed'), hasLength(1));
        expect(rig.conn.takingBackId, 'A');
        expect(rig.row.kept?.deviceId, 'A');
        expect(rig.lines('cold-start:'), isEmpty, reason: 'it is not over');

        expect(rig.during(rig.radioOn), [..._asks, 'notify']);
        rig.comesUp();
        expect(rig.lines('cold-start:').single, contains('converged at'));
        rig.expectNotWaiting();
      });
    });

    test('and not at all with 自動重連 off', () {
      withRig(remembersHandOff: true, (rig) {
        rig.setAutoReconnect(false);
        expect(rig.during(() => rig.launchedWaitingFor('A')), [
          'cold-start: not taking $_a back — 自動重連 is off @null',
          'row: clear',
        ]);
        rig.radioOn();
        rig.async.elapse(_window * 2);
        expect(rig.asked, isEmpty);
        expect(rig.conn.connectedDeviceId, isNull);
        rig.expectNotWaiting();
      });
    });
  });

  group('the unit that answers', () {
    test('is the saved one: verified, like any connect', () {
      _launch((rig) {
        rig.radioOn();
        rig.comesUp();
        rig.frame(from: 'A', mac: _macA);
        expect(rig.conn.identityVerdict, IdentityVerdict.verified);
        rig.expectNotWaiting();
      });
    });

    test('is another one: dropped, and the saved address is left alone', () {
      _launch((rig) {
        rig.radioOn();
        rig.comesUp();
        rig.events.clear();
        rig.frame(from: 'A', mac: _macX);

        expect(rig.conn.identityVerdict, IdentityVerdict.mismatch);
        expect(rig.conn.lastErrorFor('A'), 'wrong_device');
        expect(rig.cancels, 1);
        expect(rig.events.where((e) => e.startsWith('record:')), isEmpty);
        expect(rig.conn.savedDevices.single.mac, _macA);
      });
    });

    test('is drawn as what it was saved as, before it says anything', () {
      withRig(
          remembersHandOff: true,
          saved: [_record('A', productClass: ProductClass.powerBank)], (rig) {
        rig.launchedWaitingFor('A');
        rig.radioOn();
        rig.waiting();
        rig.link(const [BleLinkState.connected]);
        expect(rig.conn.resolvedClass, ProductClass.powerBank);
      });
    });

    test('and no longer once the wait for it is over', () {
      withRig(
          remembersHandOff: true,
          saved: [_record('A', productClass: ProductClass.powerBank)], (rig) {
        rig.launchedWaitingFor('A');
        rig.radioOn();
        rig.async.elapse(_window - _moment);
        expect(rig.conn.resolvedClass, ProductClass.powerBank);
        rig.async.elapse(_moment);
        expect(rig.conn.resolvedClass, ProductClass.unknown);
      });
    });

    test('and then says nothing, again and again: that is its own fault', () {
      _launch((rig) {
        rig.radioOn();
        rig.silent(ConnectionController.maxSetupFailures);
        expect(rig.conn.isSetupStalledFor('A'), isTrue);
        expect(rig.conn.isSetupStalledFor('B'), isFalse,
            reason: 'a fault filed under no unit is read as everybody\'s');
      });
    });
  });

  group('on screen, with nothing answering', () {
    test('the wait ends after the window, and the launch goes on', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.async.elapse(_window - _moment);
        expect(rig.cancels, 0);
        expect(rig.conn.takingBackId, 'A');

        expect(rig.during(() => rig.async.elapse(_moment)), [
          'restore: letting go of $_a — no link to it inside 10s on screen @A',
          'row: clear',
          'cold-start: the autoConnect for $_a did not converge — armed 610s '
              'ago, and no link to it inside 10s of this launch @A',
          'row: clear',
          'ble: disconnect',
          'notify',
        ]);
        rig.ble.held = null;
        rig.link(const [BleLinkState.disconnecting, BleLinkState.disconnected]);
        expect(rig.conn.connectedDeviceId, isNull);
        expect(rig.conn.takeBackGivenUpId, 'A');
        rig.expectNotWaiting();

        // Nothing is left that could ask again or say anything.
        final before = rig.events.length;
        rig.adapter(BluetoothAdapterState.off);
        rig.radioOn();
        rig.async.elapse(ConnectionController.autoConnectWatchdog * 2);
        expect(rig.events.skip(before), everyElement('notify'));
      });
    });

    test('so it does when the radio never came on', () {
      _launch((rig) {
        rig.adapter(BluetoothAdapterState.off);
        rig.async.elapse(_window);
        expect(rig.conn.connectedDeviceId, isNull);
        rig.expectNotWaiting();
        rig.radioOn();
        expect(rig.asked, isEmpty);
      });
    });

    test('a refusal ends it at once; the account is still given', () {
      withRig(remembersHandOff: true, (rig) {
        rig.ble.connectError = StateError('no such peripheral');
        rig.launchedWaitingFor('A');
        expect(rig.during(rig.radioOn), [
          ..._asks,
          'notify',
          'restore: adopting $_a failed: Bad state: no such peripheral @null',
          'row: clear',
          'ble: disconnect',
          'notify',
        ]);
        expect(rig.conn.connectedDeviceId, isNull);
        expect(rig.conn.takeBackGivenUpId, 'A');
        rig.expectNotWaiting();

        rig.async.elapse(_window * 2);
        expect(rig.lines('cold-start:').single, contains('did not converge'));
        expect(rig.lines('restore: letting go'), isEmpty);
      });
    });

    test('a link at the last moment is not cut', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.async.elapse(_window - _moment);
        rig.link(const [BleLinkState.connected]);
        rig.async.elapse(_window * 3);
        expect(rig.cancels, 0);
        expect(rig.conn.connectedDeviceId, 'A');
        expect(rig.lines('cold-start:').single, contains('converged at'));
      });
    });
  });

  group('off screen', () {
    test('the wait has no end, and its row stays for the next launch', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.app('paused');
        rig.async.elapse(const Duration(hours: 9));
        expect(rig.cancels, 0);
        expect(rig.conn.takingBackId, 'A');
        expect(rig.lines('cold-start:'), isEmpty, reason: 'it is not over');
        expect(rig.row.kept?.deviceId, 'A',
            reason: 'iOS can end this process too');

        rig.link(const [BleLinkState.connected, BleLinkState.ready]);
        expect(rig.lines('cold-start:').single, contains('converged at'));
        rig.frame(from: 'A', mac: _macA);
        expect(rig.conn.isOnline, isTrue);
        expect(rig.conn.identityVerdict, IdentityVerdict.verified);
        rig.expectNotWaiting();
        rig.app('resumed');
        rig.async.elapse(_window * 2);
        expect(rig.cancels, 0);
      });
    });

    test('the account of it is given when it is over, and once', () {
      for (final (how, end) in <(String, void Function(ConnectionRig))>[
        ('another unit', (rig) => rig.connect('B')),
        ('a disconnect', (rig) => unawaited(rig.conn.disconnect())),
        ('its own end', (rig) => rig.app('resumed')),
      ]) {
        _launch((rig) {
          rig.radioOn();
          rig.waiting();
          rig.app('paused');
          rig.async.elapse(const Duration(hours: 9));
          expect(rig.lines('cold-start:'), isEmpty);
          end(rig);
          rig.async.elapse(_window * 2);
          expect(rig.lines('cold-start:').single,
              contains('did not converge — armed 330'), reason: how);
        });
      }
    });

    test('opening the app again gives it the whole window', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.async.elapse(_window - _moment);
        rig.app('inactive');
        rig.app('hidden');
        rig.app('paused');
        rig.async.elapse(const Duration(minutes: 5));
        rig.app('resumed');
        rig.async.elapse(_window - _moment);
        expect(rig.cancels, 0);
        rig.async.elapse(_moment);
        expect(rig.cancels, 1);
        rig.expectNotWaiting();
      });
    });

    test('something in front of the app is not off screen', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.async.elapse(const Duration(seconds: 6));
        rig.app('inactive');
        rig.app('resumed');
        rig.async.elapse(const Duration(seconds: 4));
        expect(rig.cancels, 1);
      });
    });

    test('is where a launch iOS made starts', () {
      _launch((rig) {
        expect(rig.during(() => rig.conn.noteLaunchLifecycle('inactive')), [
          'bg-window: enter link=none launch=inactive @null',
          'notify',
        ]);
        rig.radioOn();
        rig.waiting();
        rig.async.elapse(const Duration(hours: 2));
        expect(rig.cancels, 0);
        rig.app('resumed');
        rig.async.elapse(_window);
        expect(rig.cancels, 1);
      });
    });
  });

  group('gives way', () {
    test('to a connect to another unit', () {
      _launch((rig) {
        final gate = rig.ble.connectGate = Completer<void>();
        rig.radioOn();
        rig.waiting();
        rig.ble.connectGate = null;
        rig.connect('B');
        rig.events.clear();
        // The transport answers the call that was replaced with an error.
        gate.completeError(StateError('superseded'));
        rig.async.elapse(_window * 2);

        expect(rig.conn.connectedDeviceId, isNotNull);
        expect(rig.cancels, 0, reason: 'that would be the other unit');
        expect(rig.lines('restore:'), isEmpty);
        expect(rig.conn.takeBackGivenUpId, isNull);
        rig.expectNotWaiting();
      });
    });

    test('to a connect to the same unit, which then has its own time', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.connect('A');
        expect(rig.asked, ['ble: connect A (auto)', 'ble: connect A']);
        rig.async.elapse(_window * 2);
        expect(rig.cancels, 0);
        expect(rig.conn.connectedDeviceId, 'A');
        rig.expectNotWaiting();
      });
    });

    test('to a disconnect, before and after iOS was asked', () {
      for (final asked in [false, true]) {
        _launch((rig) {
          if (asked) {
            rig.radioOn();
            rig.waiting();
          }
          unawaited(rig.conn.disconnect());
          rig.settle();
          rig.ble.held = null;
          rig.link(const [BleLinkState.disconnected]);
          final before = rig.asked.length;
          rig.radioOn();
          rig.async.elapse(_window * 2);
          expect(rig.asked.length, before);
          expect(rig.cancels, 1);
          expect(rig.conn.connectedDeviceId, isNull);
          expect(rig.conn.takeBackGivenUpId, isNull,
              reason: 'the user let it go, which is another thing');
          rig.expectNotWaiting();
        });
      }
    });

    test('to 自動重連 being turned off, which is no failure to account for',
        () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.setAutoReconnect(false);
        expect(rig.cancels, 1);
        rig.async.elapse(_window * 2);
        expect(rig.cancels, 1);
        expect(rig.lines('cold-start:'), isEmpty);
        rig.expectNotWaiting();
      });
    });

    test('to the app being closed', () {
      _launch((rig) {
        rig.radioOn();
        rig.waiting();
        rig.async.elapse(const Duration(seconds: 3));
      });
      // The rig disposes the controller; a timer left behind would fail here.
    });
  });

  // The whole launch: the row, the setting and the unit's address come out of
  // the database, the radio reports itself later, and the app says where iOS
  // started it.
  group('the app itself', () {
    late ScriptedBle ble;
    late List<String> sent;

    Future<AppServices> launch({bool auto = true, bool waiting = true}) async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await SettingsRepo(db.db)
          .saveSettings(AppSettings.defaults.copyWith(autoReconnect: auto));
      await DeviceRepo(db.db).upsertSavedDevice(_record('A', mac: _macA));
      if (waiting) {
        await AutoConnectArmRepo(db.db).write(AutoConnectArm(
            deviceId: 'A',
            armedAt: DateTime.now().subtract(const Duration(minutes: 10))));
      }
      sent = <String>[];
      ble = ScriptedBle(sent.add);
      final s = await AppServices.create(appDatabase: db, ble: ble);
      await settleServices(s);
      return s;
    }

    setUpAll(sqfliteFfiInit);

    test('waits for the radio, then checks who answers', () async {
      final s = await launch();
      addTearDown(s.dispose);
      expect(sent, isEmpty);
      expect(s.connection.connectedDeviceId, 'A');

      ble.emitAdapter(BluetoothAdapterState.on);
      await settleServices(s);
      expect(sent, ['ble: connect A (auto)']);

      ble.held = 'A';
      ble.emitLink(BleLinkState.connecting);
      ble.emitLink(BleLinkState.connected);
      ble.emitLink(BleLinkState.ready);
      await settleServices(s);
      ble.emitTelemetry(TelemetrySample(
          timestamp: DateTime.now(), deviceId: 'A', mac: _macX));
      await settleServices(s);
      expect(s.connection.identityVerdict, IdentityVerdict.mismatch);
      expect(s.connection.lastErrorFor('A'), 'wrong_device');
      expect((await s.deviceRepo.getSavedDevices()).single.mac, _macA);
      expect(await s.autoConnectArmRepo.read(), isNull);
    });

    test('goes by the saved 自動重連', () async {
      final s = await launch(auto: false);
      addTearDown(s.dispose);
      ble.emitAdapter(BluetoothAdapterState.on);
      await settleServices(s);
      expect(sent, isEmpty);
      expect(await s.autoConnectArmRepo.read(), isNull);
    });

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('says where it was started, on ${platform.name}',
          (tester) async {
        final s = (await tester.runAsync(() => launch(waiting: false)))!;
        debugDefaultTargetPlatformOverride = platform;
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pumpWidget(OpenSmartBattApp(services: s));
        final started = s.connection.inBackground;
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        final opened = s.connection.inBackground;
        await settleDb(tester, s);
        debugDefaultTargetPlatformOverride = null;

        expect(started, platform == TargetPlatform.iOS);
        expect(opened, isFalse);
      });
    }
  });
}
