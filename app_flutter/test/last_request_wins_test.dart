// Two taps in quick succession: what was asked for last is what happens.
//
// 2026-12-25. A connect waits for several things before it gets to its unit:
// for a link beside the primary to be let go, for the permission, for the unit
// before. Until then nothing stopped one that had been overtaken by the next
// tap. Two units were asked for, and the phone kept the first, which the app
// called not connected and could not end.
//
// Here: what the controller does with the requests. What the transport does with
// two of them is in double_gatt_setup_test.dart, what the phone is left with in
// phone_keeps_link_test.dart, and several links at once in
// multi_link_controller_test.dart.
import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

import 'support/connection_rig.dart';

/// Connects made from now on wait in [rig] until the answer is called.
void Function() hold(ConnectionRig rig) {
  final gate = rig.ble.permissionGate = Completer<void>();
  return () {
    if (rig.ble.permissionGate == gate) rig.ble.permissionGate = null;
    gate.complete();
    rig.settle();
  };
}

extension on ConnectionRig {
  /// What the transport was asked for, in order.
  List<String> get asked => [
        for (final e in events)
          if (e.startsWith('ble: ')) e.substring(5),
      ];

  void letGo() {
    unawaited(conn.disconnect());
    settle();
  }
}

String calledOff(String id) =>
    'connect to ${shortDeviceHash(id)} called off: something else was asked for '
    '@$id';

void main() {
  test('of two units the second one is connected, and nothing has failed', () {
    withRig((rig) {
      final go = hold(rig);
      rig.connect('A');
      rig.connect('B');
      go();
      expect(rig.asked, ['connect B']);
      expect(rig.events, contains(calledOff('A')));
      expect(rig.conn.connectedDeviceId, 'B');
      expect(rig.conn.lastErrorUnattributed, isNull);
    });
  });

  test('without the permission it is the second one that is refused', () {
    withRig((rig) {
      final go = hold(rig);
      rig.connect('A');
      rig.connect('B');
      rig.ble.permission = false;
      go();
      expect(rig.asked, isEmpty);
      expect(rig.events.where((e) => e.startsWith('connect aborted')),
          ['connect aborted: permission denied @B']);
    });
  });

  test('a disconnect calls it off, and says so', () {
    withRig((rig) {
      final go = hold(rig);
      rig.connect('A');
      expect(
          rig.atEachNotify(() => rig.conn.connectedDeviceId, rig.letGo).last,
          isNull);
      go();
      expect(rig.asked, ['disconnect']);
      expect(rig.events, contains(calledOff('A')));
      expect(rig.conn.connectedDeviceId, isNull);
    });
  });

  test('one that is under way is no more than that: the next goes ahead', () {
    withRig((rig) {
      rig.connect('A');
      rig.connect('B', error: timedOut);
      rig.connect('C');
      expect(rig.asked, ['connect A', 'connect B', 'connect C']);
      expect(rig.events, isNot(contains(calledOff('A'))));
      expect(rig.conn.lastErrorFor('B'), 'device_unreachable');
    });
  });

  group('what the app decides by itself', () {
    test('does not call off what the user asked for', () {
      withRig((rig) {
        final go = hold(rig);
        rig.connect('A');
        expect(rig.during(() => rig.connect('B', autoTrigger: 'test')), [
          'connect to ${shortDeviceHash('B')} (auto: test) left out: the user '
              'is connecting @B',
        ]);
        go();
        expect(rig.asked, ['connect A']);
        expect(rig.conn.connectedDeviceId, 'A');
      });
    });

    // detail_auto_connect_test.dart has the page.
    test('gives way to a page that is opened for another unit', () {
      withRig((rig) {
        final gate = rig.ble.connectGate = Completer<void>();
        rig.connect('A');
        expect(rig.conn.givesWay, isFalse);
        rig.letGo();
        rig.connect('A', autoTrigger: 'test');
        expect(rig.conn.givesWay, isTrue);
        gate.complete();
        rig.settle();
        expect(rig.conn.givesWay, isFalse);
      });
    });

    // The unit before can also go by itself while it is being let go of, which
    // takes as long as another unit holds the phone up. That is a lost link.
    test('nor does the next attempt to get a unit back', () {
      withRig((rig) {
        rig.adapter(BluetoothAdapterState.on);
        rig.connect('A');
        rig.link(const [
          BleLinkState.connecting,
          BleLinkState.connected,
          BleLinkState.ready,
        ]);
        final gate = rig.ble.connectGate = Completer<void>();
        rig.connect('B');
        rig.link(const [BleLinkState.disconnecting, BleLinkState.disconnected]);
        expect(rig.conn.isRetrying, isTrue);
        rig.async.elapse(reconnectBackoff(0));
        expect(rig.asked, ['connect A', 'connect B']);
        gate.complete();
        rig.settle();
      });
    });

    test('is called off by the user, and by what it decides next', () {
      for (final byHand in [true, false]) {
        withRig((rig) {
          final go = hold(rig);
          rig.connect('A', autoTrigger: 'test');
          rig.connect('B', autoTrigger: byHand ? null : 'test');
          go();
          expect(rig.asked, ['connect B']);
        });
      }
    });

    test('goes ahead once the user\'s has ended, however it did', () {
      for (final end in <void Function(ConnectionRig)>[
        (rig) => rig.connect('A'),
        (rig) => rig.connect('A', error: timedOut),
        (rig) {
          rig.ble.permission = false;
          rig.connect('A');
          rig.ble.permission = true;
        },
        (rig) {
          final go = hold(rig);
          rig.connect('A');
          rig.letGo();
          go();
        },
        (rig) {
          unawaited(rig.conn.reconnectCurrent());
          rig.settle();
        },
      ]) {
        withRig((rig) {
          end(rig);
          rig.connect('B', autoTrigger: 'test');
          expect(rig.asked.last, 'connect B');
        });
      }
    });
  });

  group('trying the same unit again', () {
    /// A failed, and the user taps 再試一次.
    void retried(void Function(ConnectionRig rig) then) => withRig((rig) {
          rig.connect('A', error: timedOut);
          rig.events.clear();
          unawaited(rig.conn.reconnectCurrent());
          then(rig);
          rig.settle();
        });

    test('is one request: let go, then connect', () {
      retried((rig) {
        rig.settle();
        expect(rig.asked, ['disconnect', 'connect A']);
      });
    });

    test('gives way to the next tap, and to a disconnect', () {
      retried((rig) {
        rig.connect('B');
        expect(rig.asked, ['disconnect', 'connect B']);
        expect(rig.events, contains(calledOff('A')));
      });
      retried((rig) {
        rig.letGo();
        expect(rig.asked, ['disconnect', 'disconnect']);
        expect(rig.conn.connectedDeviceId, isNull);
      });
    });

    test('but not to what the app decides by itself', () {
      retried((rig) {
        rig.connect('B', autoTrigger: 'test');
        expect(rig.asked, ['disconnect', 'connect A']);
      });
    });
  });

  test('from the tap on it is known that the unit before is being left', () {
    withRig((rig) {
      bool leaves(String? id) => rig.conn.isLeaving(id);
      rig.connect('A');
      expect(leaves('A'), isFalse);
      final go = hold(rig);
      rig.connect('B');
      expect([leaves('A'), leaves(null), leaves('B')], [true, true, false]);
      go();
      expect([leaves('A'), leaves(null), leaves('B')], [false, false, false]);
    });
  });

  test('and still so when a connect it has called off ends before it', () {
    withRig((rig) {
      final goA = hold(rig);
      rig.connect('A');
      final goB = hold(rig);
      rig.connect('B');
      goA();
      expect(rig.events, contains(calledOff('A')));
      expect(rig.conn.isLeaving('A'), isTrue);
      rig.connect('C', autoTrigger: 'test');
      expect(rig.asked, isEmpty);
      goB();
      expect(rig.asked, ['connect B']);
    });
  });

  // The transport makes such a connect give way by itself.
  test('one that is overtaken in the transport says so in the log', () {
    withRig((rig) {
      final gate = rig.ble.connectGate = Completer<void>();
      rig.connect('A');
      rig.ble.connectGate = null;
      rig.connect('B');
      expect(rig.events, isNot(contains(calledOff('A'))));
      gate.complete();
      rig.settle();
      expect(rig.events, contains(calledOff('A')));
      expect(rig.conn.lastErrorFor('A'), isNull);
    });
  });

  // iOS may have kept a link for this launch. A connect to that unit takes it
  // over, so one that is called off leaves it with nobody.
  group('a link iOS kept for the unit', () {
    test('is no longer the business of an app that has been closed', () {
      withRig((rig) {
        rig.adapter(BluetoothAdapterState.on);
        rig.conn.watchKeptLinks();
        final go = hold(rig);
        rig.connect('A');
        rig.close();
        rig.ble.bringsBack('K');
        go();
        expect(rig.asked, isNot(contains('let go of K')));
      });
    });

    for (final (what, next) in <(String, void Function(ConnectionRig))>[
      ('another unit', (rig) => rig.connect('B')),
      ('a disconnect', (rig) => rig.letGo()),
    ]) {
      test('is let go when $what calls the connect off', () {
        withRig((rig) {
          rig.adapter(BluetoothAdapterState.on);
          rig.conn.watchKeptLinks();
          final go = hold(rig);
          rig.connect('A');
          rig.ble.bringsBack('A');
          rig.settle();
          expect(rig.asked, isEmpty, reason: 'the connect is on its way to it');
          next(rig);
          go();
          expect(rig.asked, contains('let go of A'));
          expect(rig.asked, isNot(contains('connect A')));
        });
      });
    }
  });
}
