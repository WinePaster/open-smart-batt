// The unit last asked for, once nothing is happening about it any more
// ([ConnectionController.idleTarget]).
//
// Such a unit stays the controller's, because its page says what came of it.
// With several units that kept it out of the multi-link controller's care, which
// since 2026-12-25 takes it over when no page is open: see the group "the unit
// last opened is not there" in multi_link_controller_test.dart. This file is
// about when that may happen, and about what it leaves behind.
import 'dart:async' show Completer;

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

import 'support/connection_rig.dart';

void main() {
  /// A was asked for and is not there.
  void unanswered(ConnectionRig rig) {
    final gate = rig.ble.connectGate = Completer<void>();
    rig.connect('A');
    rig.link(const [BleLinkState.connecting, BleLinkState.disconnected]);
    gate.completeError(timedOut);
    rig.settle();
    rig.ble.connectGate = null;
  }

  /// A was `ready` and is lost, with the radio on.
  void lost(ConnectionRig rig) {
    rig.adapter(BluetoothAdapterState.on);
    rig.connect('A');
    rig.link(const [
      BleLinkState.connecting,
      BleLinkState.connected,
      BleLinkState.ready,
      BleLinkState.disconnected,
    ]);
  }

  group('it is idle', () {
    test('when it did not answer', () {
      withRig((rig) {
        expect(rig.conn.idleTarget, isNull, reason: 'nothing asked for yet');
        unanswered(rig);
        expect(rig.conn.idleTarget, 'A');
        rig.conn.disconnect();
        rig.settle();
        expect(rig.conn.idleTarget, isNull, reason: 'the user let go of it');
      });
    });

    test('not while it is asked for', () {
      withRig((rig) {
        final allowed = rig.ble.permissionGate = Completer<void>();
        final answers = rig.ble.connectGate = Completer<void>();
        rig.connect('A');
        expect(rig.conn.connectedDeviceId, 'A');
        expect(rig.conn.idleTarget, isNull, reason: 'may it?');
        allowed.complete();
        rig.settle();
        expect(rig.conn.isBusy, isFalse, reason: 'the link says nothing yet');
        expect(rig.conn.idleTarget, isNull);
        answers.completeError(timedOut);
        rig.settle();
        expect(rig.conn.idleTarget, 'A');
      });
    });

    test('not while it has a link', () {
      withRig((rig) {
        rig.connect('A');
        for (final s in const [
          BleLinkState.connecting,
          BleLinkState.connected,
          BleLinkState.ready,
          BleLinkState.disconnecting,
        ]) {
          rig.link([s]);
          expect(rig.conn.idleTarget, isNull, reason: s.name);
        }
      });
    });

    // Five attempts, and each is announced, made, and refused.
    test('not before the last attempt to get it back is over', () {
      withRig((rig) {
        lost(rig);
        for (var i = 0; i < ConnectionController.maxReconnectAttempts; i++) {
          expect(rig.conn.isRetrying, isTrue);
          expect(rig.conn.idleTarget, isNull, reason: 'attempt ${i + 1} is due');
          final gate = rig.ble.connectGate = Completer<void>();
          rig.async.elapse(reconnectBackoff(i));
          expect(rig.conn.isRetrying || rig.conn.isBusy, isFalse);
          expect(rig.conn.idleTarget, isNull, reason: 'attempt ${i + 1} is made');
          gate.completeError(timedOut);
          rig.settle();
        }
        expect(rig.conn.lastErrorFor('A'), 'reconnect_exhausted');
        expect(rig.conn.idleTarget, 'A');
      });
    });

    test('not while it is waited for', () {
      withRig((rig) {
        lost(rig);
        rig.ble.connectError =
            PlatformException(code: 'connect', message: 'needs the radio');
        rig.adapter(BluetoothAdapterState.off);
        expect(rig.conn.isRetrying, isFalse);
        expect(rig.conn.idleTarget, isNull);
        rig.async.elapse(const Duration(hours: 1));
        expect(rig.conn.idleTarget, isNull, reason: 'however long that takes');
      });
      withRig((rig) {
        rig.launchedWaitingFor('A');
        expect(rig.conn.connectedDeviceId, 'A');
        expect(rig.conn.idleTarget, isNull, reason: 'iOS is asked for it');
      });
    });
  });

  group('released', () {
    List<String> release(ConnectionRig rig) =>
        rig.during(rig.conn.releaseIdleTarget);

    test('it is nobody\'s, and what came of it stands', () {
      withRig(saved: const [
        SavedDevice(id: 'A', alias: 'A', productClass: ProductClass.powerBank)
      ], (rig) {
        unanswered(rig);
        expect(rig.conn.displayClass, ProductClass.powerBank);
        expect(release(rig), ['notify']);
        expect(rig.conn.connectedDeviceId, isNull);
        expect(rig.conn.displayClass, ProductClass.unknown);
        expect(rig.conn.lastErrorFor('A'), 'device_unreachable');
        expect(rig.conn.releasedIdleId, 'A');
        expect(release(rig), isEmpty, reason: 'there is none any more');
        expect(rig.conn.releasedIdleId, 'A');
      });
    });

    test('only if it is idle', () {
      withRig((rig) {
        lost(rig);
        expect(release(rig), isEmpty);
        expect(rig.conn.connectedDeviceId, 'A');
        expect(rig.conn.isRetrying, isTrue);
        expect(rig.conn.releasedIdleId, isNull);
      });
    });

    test('and it is over when a unit is asked for again', () {
      for (final id in ['A', 'B']) {
        withRig((rig) {
          unanswered(rig);
          rig.conn.releaseIdleTarget();
          rig.connect(id);
          expect(rig.conn.releasedIdleId, isNull);
        });
      }
    });
  });

  group('a unit has come up on another link', () {
    void comesUp(ConnectionRig rig, String id) =>
        rig.conn.noteReadyElsewhere(id);

    test('its failure is over, and the count towards giving up', () {
      withRig((rig) {
        for (var i = 0; i < ConnectionController.maxReachFailures; i++) {
          unanswered(rig);
        }
        rig.conn.releaseIdleTarget();
        expect(rig.conn.isUnreachableRunFor('A'), isTrue);
        expect(rig.during(() => comesUp(rig, 'A')), ['notify']);
        expect(rig.conn.lastErrorFor('A'), isNull);
        expect(rig.conn.isUnreachableRunFor('A'), isFalse);
        expect(rig.conn.releasedIdleId, isNull);
        expect(rig.during(() => comesUp(rig, 'A')), isEmpty,
            reason: 'nothing to tell the second time');
      });
    });

    test('another unit\'s is not', () {
      withRig((rig) {
        unanswered(rig);
        rig.conn.releaseIdleTarget();
        expect(rig.during(() => comesUp(rig, 'B')), isEmpty);
        expect(rig.conn.lastErrorFor('A'), 'device_unreachable');
        expect(rig.conn.releasedIdleId, 'A');
      });
    });

    // Only this controller compares the address a unit answers with.
    test('but not that it was the wrong one', () {
      const mac = 'C0:00:00:00:00:01';
      withRig(
          saved: const [SavedDevice(id: 'A', alias: 'A', mac: mac)], (rig) {
        rig.connect('A');
        rig.link(const [BleLinkState.connecting, BleLinkState.connected]);
        rig.frame(from: 'A', mac: 'C0:00:00:00:00:02');
        expect(rig.conn.lastErrorFor('A'), 'wrong_device');
        comesUp(rig, 'A');
        expect(rig.conn.lastErrorFor('A'), 'wrong_device');
      });
    });
  });
}
