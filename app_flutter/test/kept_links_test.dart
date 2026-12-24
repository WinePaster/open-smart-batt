// What iOS kept for the app when it ended it: links that were up, and connects
// that were pending and come through later.
//
// 2026-12-24 review. The row a dropped link leaves (take_back_test.dart) says
// nothing about these, so the phone held a unit that the app called 未連線, and
// that no scan could find, because a unit that is connected does not advertise.
//
// Here: which of them the primary takes, and when the phone is told to let go.
// Several units at once are in multi_link_controller_test.dart, and what the
// phone and the plugin do is in phone_keeps_link_test.dart.
import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

import 'support/connection_rig.dart';

const on = BluetoothAdapterState.on;
const off = BluetoothAdapterState.off;

SavedDevice unit(String id,
        {bool stale = false,
        ProductClass productClass = ProductClass.smartBattery}) =>
    SavedDevice(
        id: id,
        alias: id,
        name: 'RCE-X',
        stale: stale,
        productClass: productClass);

/// A launch on a phone that holds [kept], with [saved] in the app, the unit
/// used last first.
void launch(Set<String> kept, void Function(ConnectionRig rig) body,
        {List<SavedDevice>? saved, bool radio = true, bool looks = true}) =>
    withRig(saved: saved ?? [unit('A'), unit('B')], (rig) {
      rig.ble.kept.addAll(kept);
      if (looks) rig.conn.watchKeptLinks();
      if (radio) rig.adapter(on);
      body(rig);
    });

extension on ConnectionRig {
  /// What was done about the links, in order.
  List<String> get done => [
        for (final e in events)
          if (e.startsWith('ble: ')) e.substring(5),
      ];

  void comesUp() => link(const [
        BleLinkState.connecting,
        BleLinkState.connected,
        BleLinkState.ready,
      ]);
}

void main() {
  group('the primary takes it', () {
    test('when the radio is on: iOS refuses a connect before', () {
      launch({'A'}, radio: false, (rig) {
        expect(rig.events, isEmpty);
        expect(rig.during(() => rig.adapter(on)), [
          'restore: adopting ${shortDeviceHash('A')} — re-registering the '
              'pending connect the previous process left behind @null',
          'ble: connect A (auto)',
          'restore: links of the last process: '
              '${shortDeviceHash('A')}=primary @null',
          'notify',
        ], reason: 'before the listeners, like a unit that was waited for');
        rig.comesUp();
        expect(rig.conn.isOnlineFor('A'), isTrue);
        expect(rig.conn.lastErrorUnattributed, isNull);
      });
    });

    test('at once if the radio is on by then', () {
      launch({'A'}, looks: false, (rig) {
        expect(rig.done, isEmpty);
        rig.conn.watchKeptLinks();
        expect(rig.done, ['connect A (auto)']);
      });
    });

    test('also when it only comes back later', () {
      launch({}, (rig) {
        rig.async.elapse(const Duration(hours: 9));
        rig.ble.bringsBack('B');
        rig.settle();
        expect(rig.done, ['connect B (auto)']);
        expect(rig.conn.takingBackId, 'B');
      });
    });

    test('and gives up like on any unit it takes back', () {
      launch({'A'}, (rig) {
        rig.async.elapse(ConnectionController.coldReconcileGrace);
        expect(rig.done, ['connect A (auto)', 'disconnect']);
        expect(rig.conn.connectedDeviceId, isNull);
        expect(rig.conn.lastErrorUnattributed, isNull,
            reason: 'nobody asked for it');
      });
    });

    test('the unit used last, if there are several', () {
      launch({'B', 'A'}, (rig) {
        expect(rig.done, ['connect A (auto)', 'let go of B']);
      });
    });

    test('a power bank only if there is nothing else', () {
      final saved = [unit('PB', productClass: ProductClass.powerBank), unit('B')];
      launch({'PB', 'B'}, saved: saved, (rig) {
        expect(rig.done, ['connect B (auto)', 'let go of PB']);
      });
      launch({'PB'}, saved: saved, (rig) {
        expect(rig.done, ['connect PB (auto)']);
      });
    });
  });

  group('the phone lets go of it', () {
    test('with 自動重連 off', () {
      launch({'A'}, radio: false, (rig) {
        rig.setAutoReconnect(false);
        rig.events.clear();
        expect(rig.during(() => rig.adapter(on)), [
          'ble: let go of A',
          'restore: links of the last process: '
              '${shortDeviceHash('A')}=dropped @null',
          'notify',
        ]);
        expect(rig.conn.connectedDeviceId, isNull);
      });
    });

    test('when it is no unit of ours', () {
      launch({'X'}, (rig) {
        expect(rig.done, ['let go of X']);
        expect(rig.conn.connectedDeviceId, isNull);
      });
    });

    test('when the record is no longer good for a connect', () {
      launch({'A'}, saved: [unit('A', stale: true)], (rig) {
        expect(rig.done, ['let go of A']);
      });
    });

    test('when the user has opened another unit', () {
      launch({}, (rig) {
        rig.connect('B');
        rig.ble.bringsBack('A');
        rig.settle();
        expect(rig.done, ['connect B', 'let go of A']);
        expect(rig.conn.connectedDeviceId, 'B');
      });
    });

    test('when the user has just ended a link', () {
      launch({}, (rig) {
        rig.connect('B');
        unawaited(rig.conn.disconnect());
        rig.settle();
        rig.ble.bringsBack('A');
        rig.settle();
        expect(rig.done, ['connect B', 'disconnect', 'let go of A']);
        expect(rig.conn.connectedDeviceId, isNull);
      });
    });
  });

  group('nothing is done', () {
    test('about the unit the user is just opening', () {
      launch({}, (rig) {
        rig.ble.permissionGate = Completer<void>();
        rig.connect('A');
        expect(rig.during(() => rig.ble.bringsBack('A')), isEmpty,
            reason: 'nor is there a line about it');
        rig.ble.permissionGate!.complete();
        rig.settle();
        expect(rig.done, ['connect A']);
      });
    });

    test('while the radio is off', () {
      launch({}, (rig) {
        rig.adapter(off);
        rig.ble.bringsBack('A');
        rig.settle();
        expect(rig.done, isEmpty);
      });
    });

    test('on a phone that keeps nothing (Android)', () {
      launch({'A'}, looks: false, (rig) {
        rig.adapter(off);
        rig.adapter(on);
        expect(rig.done, isEmpty);
      });
    });
  });
}
