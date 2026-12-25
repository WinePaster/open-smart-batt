// The radio goes off under a link, and comes back.
//
// 2026-12-24 review. iOS refuses a connect while the radio is off, so the
// hand-off a dropped link gets ([ConnectionController.armAutoConnect]) was
// refused, and five more attempts in the next minute were refused as well.
// Turned back on after that, the phone had the unit again within a second,
// because the plugin asks for it by itself, and the app had given up on it.
//
// `armAutoConnect` is called by hand: its platform gate is false on a test
// host. What the plugin and the phone do with it is phone_keeps_link_test.dart.
//
// 2026-12-25: on Android there is no hand-off, so those five attempts were all
// there was, and a unit did not come back once Bluetooth had been off for more
// than a minute. See the group about it at the end.
import 'dart:async' show Completer;

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/state/state.dart';

import 'support/connection_rig.dart';

/// What the plugin answers every connect with while the radio is off
/// (FlutterBluePlusPlugin.m 7.0.3, :331).
final needsRadio = PlatformException(
    code: 'connect',
    message: 'bluetooth must be turned on. (CBManagerStatePoweredOff)');

const on = BluetoothAdapterState.on;
const off = BluetoothAdapterState.off;

/// How the plugin reports a Bluetooth service that iOS is restarting.
const resetting = BluetoothAdapterState.turningOn;

/// A link to [id] that was `ready`.
void live(ConnectionRig rig, {String id = 'A'}) {
  if (!rig.conn.isAdapterOn) rig.adapter(on);
  rig.connect(id);
  rig.link(const [
    BleLinkState.connecting,
    BleLinkState.connected,
    BleLinkState.ready,
  ]);
}

/// The radio goes, and the link with it. The plugin reports them in this order.
void loses(ConnectionRig rig, {BluetoothAdapterState as = off}) {
  rig.adapter(as);
  rig.ble.connectError = needsRadio;
  rig.link(const [BleLinkState.disconnected]);
  rig.conn.armAutoConnect();
  rig.settle();
}

/// …and comes back. Answers what the transport was asked to do on that edge.
List<String> regains(ConnectionRig rig) {
  rig.ble.connectError = null;
  return calls(rig, () => rig.adapter(on));
}

List<String> calls(ConnectionRig rig, void Function() body) =>
    [for (final e in rig.during(body)) if (e.startsWith('ble: ')) e];

Iterable<String> lines(ConnectionRig rig) =>
    rig.events.where((e) => e.startsWith('auto-reconnect'));

void main() {
  group('a link that went down with the radio', () {
    test('is not tried again before the radio is back', () {
      withRig((rig) {
        live(rig);
        loses(rig);
        expect(lines(rig).last,
            contains('could not be armed (bluetooth_off) — waiting for the radio'));
        expect(rig.conn.isRetrying, isFalse);
        expect(rig.conn.isAutoConnectArmed, isTrue, reason: 'still wanted');
        expect(rig.conn.connectedDeviceId, 'A');
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
        expect(calls(rig, () => rig.async.elapse(const Duration(hours: 3))),
            isEmpty);
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off',
            reason: 'no give-up either: Bluetooth is what is missing');
      });
    });

    test('the page is told what is missing', () {
      withRig((rig) {
        live(rig);
        rig.adapter(off);
        rig.link(const [BleLinkState.disconnected]);
        rig.ble.connectError = needsRadio;
        expect(
            rig
                .atEachNotify(() => rig.conn.lastErrorFor('A'),
                    rig.conn.armAutoConnect)
                .last,
            'bluetooth_off');
      });
    });

    test('is asked for the moment the radio is back, once', () {
      withRig((rig) {
        live(rig);
        loses(rig);
        rig.async.elapse(const Duration(minutes: 5));
        expect(regains(rig), ['ble: connect A (auto)']);
        expect(rig.conn.lastErrorFor('A'), isNull);
        rig.link(const [
          BleLinkState.connecting,
          BleLinkState.connected,
          BleLinkState.ready,
        ]);
        expect(rig.conn.isOnline, isTrue);
        expect(rig.conn.isAutoConnectArmed, isFalse);
        expect(calls(rig, () => rig.async.elapse(const Duration(hours: 1))),
            isEmpty);
      });
    });

    test('has the usual 180 s from then on', () {
      withRig((rig) {
        live(rig);
        loses(rig);
        rig.async.elapse(const Duration(minutes: 5));
        regains(rig);
        rig.link(const [BleLinkState.connecting]);
        rig.async.elapse(ConnectionController.autoConnectWatchdog -
            const Duration(seconds: 1));
        expect(rig.conn.isAutoConnectArmed, isTrue);
        rig.async.elapse(const Duration(seconds: 2));
        expect(rig.conn.isAutoConnectArmed, isFalse);
        expect(rig.conn.lastErrorFor('A'), 'autoconnect_timeout');
      });
    });

    test('waits again when the radio goes off again', () {
      withRig((rig) {
        live(rig);
        loses(rig);
        regains(rig);
        rig.link(const [
          BleLinkState.connecting,
          BleLinkState.connected,
          BleLinkState.ready,
        ]);
        loses(rig);
        expect(rig.conn.isAutoConnectArmed, isTrue);
        expect(regains(rig), ['ble: connect A (auto)']);
      });
    });

    // 14 of the 23 refusals in the field logs. The error it was filed under
    // then, `device_stale`, is about a unit the phone no longer knows.
    test('Bluetooth restarted by iOS itself is no error of anybody', () {
      withRig((rig) {
        live(rig);
        loses(rig, as: resetting);
        expect(lines(rig).last,
            contains('could not be armed (turningOn) — waiting for the radio'));
        expect(rig.conn.lastErrorFor('A'), isNull);
        expect(rig.conn.isAutoConnectArmed, isTrue);
        expect(regains(rig), ['ble: connect A (auto)']);
      });
    });

    test('…until the user switches it off as well: then the page says so', () {
      for (final (state, code) in const [
        (off, 'bluetooth_off'),
        (BluetoothAdapterState.unauthorized, 'bluetooth_unauthorized'),
      ]) {
        withRig((rig) {
          live(rig);
          loses(rig, as: resetting);
          expect(
              rig
                  .atEachNotify(() => rig.conn.lastErrorFor('A'),
                      () => rig.adapter(state))
                  .last,
              code);
          expect(regains(rig), ['ble: connect A (auto)']);
          expect(rig.conn.lastErrorFor('A'), isNull);
        });
      }
    });

    test('Bluetooth off with nothing waiting for it is no error', () {
      withRig((rig) {
        rig.adapter(on);
        rig.adapter(off);
        expect(rig.conn.lastErrorUnattributed, isNull);
      });
    });

    test('is remembered for the next launch only once iOS has been asked', () {
      withRig((rig) {
        live(rig);
        loses(rig);
        expect(rig.row.kept, isNull, reason: 'iOS was not asked for anything');
        regains(rig);
        expect(rig.row.kept?.deviceId, 'A');
      }, remembersHandOff: true);
    });
  });

  group('the wait for the radio ends', () {
    void endsWith(void Function(ConnectionRig rig) body) => withRig((rig) {
          live(rig);
          loses(rig);
          body(rig);
          rig.settle();
          expect(rig.conn.isAutoConnectArmed, isFalse);
          expect(regains(rig), isEmpty);
        });

    test('when the user disconnects', () {
      endsWith((rig) => rig.conn.disconnect());
    });

    test('when the user opens another unit', () {
      endsWith((rig) {
        rig.connect('B');
        expect(rig.conn.lastErrorFor('B'), 'bluetooth_off');
        expect(rig.ble.withdrawals, 1, reason: 'the phone lets A go as well');
      });
    });

    test('when 自動重連 is turned off', () {
      endsWith((rig) {
        expect(calls(rig, () => rig.setAutoReconnect(false)),
            ['ble: disconnect']);
        expect(lines(rig).last, contains('stood down'));
      });
    });

    test('but not when the user asks for the same unit again', () {
      withRig((rig) {
        live(rig);
        loses(rig);
        rig.connect('A');
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
        expect(regains(rig), ['ble: connect A (auto)']);
      });
    });

    test('nor when it does so while iOS restarts its Bluetooth service', () {
      withRig((rig) {
        live(rig);
        loses(rig, as: resetting);
        expect(calls(rig, () => rig.connect('A')), isEmpty);
        expect(rig.events, contains(contains('connect aborted: turningOn')));
        expect(rig.conn.lastErrorFor('A'), isNull);
        expect(regains(rig), ['ble: connect A (auto)']);
      });
    });

    test('nor when the radio went off only after iOS had been asked', () {
      withRig((rig) {
        live(rig);
        rig.link(const [BleLinkState.disconnected]);
        rig.conn.armAutoConnect();
        rig.link(const [BleLinkState.connecting]);
        rig.adapter(off);
        expect(calls(rig, () => rig.connect('A')), ['ble: disconnect']);
        rig.link(const [BleLinkState.disconnected]);
        expect(regains(rig), ['ble: connect A (auto)']);
      });
    });

    test('a connect that is refused starts no wait of its own', () {
      withRig((rig) {
        rig.adapter(on);
        rig.adapter(off);
        rig.connect('A');
        expect(rig.conn.isAutoConnectArmed, isFalse);
        expect(regains(rig), isEmpty);
      });
    });
  });

  // The plugin goes on asking the phone for a unit until it is told not to.
  group('what the phone was asked for is taken back', () {
    /// The link was given back by iOS, so the plugin has it on its list, and is
    /// lost again before it is `ready`.
    void lostInSetup(ConnectionRig rig) {
      live(rig);
      rig.link(const [BleLinkState.disconnected]);
      rig.conn.armAutoConnect();
      rig.silent();
      expect(rig.conn.isRetrying, isTrue);
      expect(rig.ble.withdrawals, 0, reason: 'the unit is still wanted');
    }

    test('when the attempts have run out', () {
      withRig((rig) {
        lostInSetup(rig);
        rig.ble.connectError = timedOut;
        for (var i = 0;
            i < 60 && rig.conn.lastErrorFor('A') != 'reconnect_exhausted';
            i++) {
          expect(rig.ble.withdrawals, 0);
          rig.async.elapse(const Duration(seconds: 1));
          if (!rig.conn.isRetrying) {
            rig.link(const [
              BleLinkState.connecting,
              BleLinkState.disconnected,
            ]);
          }
        }
        expect(rig.conn.lastErrorFor('A'), 'reconnect_exhausted');
        expect(rig.ble.withdrawals, 1);
      });
    });

    test('when the unit comes up and says nothing, three times', () {
      withRig((rig) {
        lostInSetup(rig);
        rig.silent(2);
        expect(rig.conn.isSetupStalledFor('A'), isTrue);
        expect(rig.ble.withdrawals, 1);
      });
    });

    test('when 自動重連 is turned off between two attempts', () {
      withRig((rig) {
        lostInSetup(rig);
        rig.setAutoReconnect(false);
        expect(rig.conn.isRetrying, isFalse);
        expect(rig.ble.withdrawals, 1);
      });
    });

    test('and during one, when that one has failed', () {
      withRig((rig) {
        lostInSetup(rig);
        rig.async.elapse(const Duration(seconds: 4));
        rig.link(const [BleLinkState.connecting]);
        expect(rig.conn.isRetrying, isFalse);
        rig.setAutoReconnect(false);
        expect(rig.ble.withdrawals, 0, reason: 'the attempt may still land');
        rig.link(const [BleLinkState.disconnected]);
        expect(rig.conn.isRetrying, isFalse);
        expect(rig.ble.withdrawals, 1);
      });
    });

    // Leaving A starts the wait of 2 s before a retry, and nothing stops it
    // when B answers sooner. 自動重連 is about what the app starts.
    for (final upTo in const [BleLinkState.connecting, BleLinkState.ready]) {
      test('but a unit the user has just opened stays ($upTo)', () {
        withRig((rig) {
          live(rig);
          rig.connect('B');
          rig.link(const [
            BleLinkState.disconnecting,
            BleLinkState.disconnected,
            BleLinkState.connecting,
          ]);
          if (upTo == BleLinkState.ready) {
            rig.link(const [BleLinkState.connected, BleLinkState.ready]);
          }
          expect(rig.conn.isRetrying, isTrue);
          expect(calls(rig, () => rig.setAutoReconnect(false)), isEmpty);
          expect(rig.conn.isRetrying, isFalse);
        });
      });
    }

    test('not while the phone is waiting for the unit', () {
      withRig((rig) {
        rig.adapter(on);
        rig.connect('A');
        rig.conn.armAutoConnect();
        rig.link(const [BleLinkState.disconnected]); // of the link before
        expect(rig.conn.isAutoConnectArmed, isTrue);
        expect(rig.conn.isRetrying, isFalse);
        expect(rig.ble.withdrawals, 0);
      });
    });

    test('not while this launch is still waiting for the radio', () {
      withRig((rig) {
        rig.launchedWaitingFor('A');
        final gate = rig.ble.connectGate = Completer<void>();
        rig.adapter(on);
        rig.link(const [BleLinkState.connecting]);
        rig.adapter(off);
        gate.completeError(needsRadio);
        rig.link(const [BleLinkState.disconnected]);
        expect(rig.conn.takingBackId, 'A');
        expect(rig.ble.withdrawals, 0);
      }, remembersHandOff: true);
    });
  });

  // A page that is opened meanwhile goes first: detail_auto_connect_test.dart.
  group('a unit is asked for again because the radio is back', () {
    void asked(String what,
        {required void Function(ConnectionRig rig) drops,
        required void Function(ConnectionRig rig) over}) {
      test('until $what', () {
        withRig((rig) {
          live(rig);
          expect(rig.conn.givesWay, isFalse);
          drops(rig);
          expect(rig.conn.givesWay, isFalse, reason: 'not yet');
          regains(rig);
          expect(rig.conn.givesWay, isTrue);
          over(rig);
          expect(rig.conn.givesWay, isFalse);
          // From here on a lost link is only that.
          live(rig, id: rig.conn.connectedDeviceId ?? 'A');
          rig.link(const [BleLinkState.disconnected]);
          expect(rig.conn.isRetrying, isTrue);
          expect(rig.conn.givesWay, isFalse);
        });
      });
    }

    void android(ConnectionRig rig) {
      rig.adapter(off);
      rig.link(const [BleLinkState.disconnected]);
    }

    asked('it answers',
        drops: android,
        over: (rig) {
          final gate = rig.ble.connectGate = Completer<void>();
          rig.async.elapse(const Duration(seconds: 2));
          expect(rig.conn.isRetrying, isFalse);
          expect(rig.conn.givesWay, isTrue, reason: 'being tried');
          rig.link(const [BleLinkState.connecting]);
          expect(rig.conn.givesWay, isTrue);
          rig.link(const [BleLinkState.connected]);
          expect(rig.conn.givesWay, isFalse);
          rig.ble.connectGate = null;
          gate.complete();
          rig.settle();
        });
    asked('all attempts have failed',
        drops: android,
        over: (rig) {
          rig.ble.connectError = timedOut;
          for (var i = 0; i < ConnectionController.maxReconnectAttempts; i++) {
            expect(rig.conn.givesWay, isTrue);
            rig.async.elapse(reconnectBackoff(i));
            rig.link(const [
              BleLinkState.connecting,
              BleLinkState.disconnected,
            ]);
          }
          rig.ble.connectError = null;
        });
    asked('the iPhone has waited for it long enough',
        drops: loses,
        over: (rig) => rig.async.elapse(
            ConnectionController.autoConnectWatchdog +
                const Duration(minutes: 1)));
    asked('the user opens another one',
        drops: android, over: (rig) => rig.connect('B'));
    asked('the user lets it go',
        drops: android, over: (rig) {
          rig.conn.disconnect();
          rig.settle();
        });
  });

  // Android: the attempts are the app's own, 2, 4, 8, 16 and 30 s apart.
  group('the attempts wait for the radio as well', () {
    const turningOff = BluetoothAdapterState.turningOff;
    const turningOn = BluetoothAdapterState.turningOn;

    /// The user switches Bluetooth off under a link. Android says so first, and
    /// then drops the link.
    void switchedOff(ConnectionRig rig) {
      live(rig);
      rig.adapter(turningOff);
      rig.link(const [BleLinkState.disconnected]);
      rig.adapter(off);
    }

    /// The attempt that is due next is made, and does not reach the unit.
    void attempt(ConnectionRig rig) {
      rig.ble.connectError = timedOut;
      rig.async.elapse(reconnectBackoff(rig.conn.reconnectAttempts - 1));
      rig.link(const [BleLinkState.connecting, BleLinkState.disconnected]);
    }

    List<String> waits(ConnectionRig rig, Duration d) =>
        calls(rig, () => rig.async.elapse(d));

    test('none is made without it, and none is used up', () {
      withRig((rig) {
        live(rig);
        rig.adapter(turningOff);
        rig.link(const [BleLinkState.disconnected]);
        expect(lines(rig).last,
            contains('waiting for the radio (bluetooth_off)'));
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off',
            reason: 'for the second until it is off as well');
        rig.adapter(off);
        expect(rig.conn.isRetrying, isFalse);
        expect(rig.conn.isAutoConnectArmed, isTrue, reason: 'still wanted');
        expect(rig.conn.connectedDeviceId, 'A');
        expect(waits(rig, const Duration(hours: 3)), isEmpty);
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
        expect(lines(rig), hasLength(1));

        rig.adapter(turningOn);
        expect(waits(rig, const Duration(seconds: 3)), isEmpty);
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
        rig.adapter(on);
        expect(rig.conn.lastErrorFor('A'), isNull);
        expect(rig.conn.reconnectAttempts, 1);
        expect(waits(rig, const Duration(seconds: 2)), ['ble: connect A']);
        rig.link(const [
          BleLinkState.connecting,
          BleLinkState.connected,
          BleLinkState.ready,
        ]);
        expect(rig.conn.isAutoConnectArmed, isFalse);
        expect(waits(rig, const Duration(hours: 1)), isEmpty);
      });
    });

    test('also when the link went before the phone said why', () {
      withRig((rig) {
        live(rig);
        rig.link(const [BleLinkState.disconnected]);
        expect(rig.conn.isRetrying, isTrue);
        rig.adapter(off);
        expect(rig.conn.isRetrying, isFalse);
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
        expect(waits(rig, const Duration(minutes: 5)), isEmpty);
        rig.adapter(on);
        expect(waits(rig, const Duration(seconds: 2)), ['ble: connect A']);
      });
    });

    test('a phone that does not know its radio yet is not without one', () {
      withRig((rig) {
        live(rig);
        rig.link(const [BleLinkState.disconnected]);
        rig.adapter(BluetoothAdapterState.unknown);
        expect(rig.conn.reconnectAttempts, 1);
        expect(waits(rig, const Duration(seconds: 2)), ['ble: connect A']);
      });
    });

    test('an attempt the radio cut short does not count: five are left', () {
      withRig((rig) {
        live(rig);
        rig.link(const [BleLinkState.disconnected]);
        attempt(rig);
        attempt(rig);
        expect(rig.conn.reconnectAttempts, 3);
        final gate = rig.ble.connectGate = Completer<void>();
        rig.async.elapse(const Duration(seconds: 8));
        rig.link(const [BleLinkState.connecting]);
        rig.adapter(off);
        rig.link(const [BleLinkState.disconnected]);
        gate.completeError(needsRadio);
        rig.settle();
        rig.ble.connectGate = null;
        expect(rig.conn.isRetrying, isFalse);
        expect(lines(rig), [contains('waiting for the radio')]);
        expect(waits(rig, const Duration(minutes: 5)), isEmpty);

        rig.adapter(on);
        for (var i = 1; i <= ConnectionController.maxReconnectAttempts; i++) {
          expect(rig.conn.reconnectAttempts, i);
          attempt(rig);
        }
        expect(rig.conn.lastErrorFor('A'), 'reconnect_exhausted');
        rig.adapter(off);
        rig.adapter(on);
        expect(waits(rig, const Duration(minutes: 5)), isEmpty,
            reason: 'given up on with the radio on: that is for the user');
      });
    });

    test('a unit that was never reached is not waited for', () {
      withRig((rig) {
        rig.adapter(on);
        rig.connect('A');
        rig.link(const [BleLinkState.connecting]);
        rig.adapter(off);
        rig.link(const [BleLinkState.disconnected]);
        expect(rig.conn.isAutoConnectArmed, isFalse);
        rig.adapter(on);
        expect(waits(rig, const Duration(minutes: 5)), isEmpty);
      });
    });

    test('the wait ends with what the user does', () {
      for (final body in <void Function(ConnectionRig)>[
        (rig) => rig.conn.disconnect(),
        (rig) => rig.setAutoReconnect(false),
        (rig) => rig.connect('B'),
      ]) {
        withRig((rig) {
          switchedOff(rig);
          body(rig);
          rig.settle();
          expect(rig.conn.isAutoConnectArmed, isFalse);
          rig.adapter(on);
          expect(waits(rig, const Duration(minutes: 5)), isEmpty);
        });
      }
    });

    test('but not when the user asks for the same unit again', () {
      withRig((rig) {
        switchedOff(rig);
        rig.connect('A');
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
        rig.adapter(on);
        expect(waits(rig, const Duration(seconds: 2)), ['ble: connect A']);
      });
    });

    // Bluetooth takes a second or two to go on or off. A connect is refused
    // for that long as well, and it used to end the wait.
    for (final state in const [turningOff, turningOn]) {
      test('nor if Bluetooth is only on its way (${state.name})', () {
        withRig((rig) {
          live(rig);
          rig.adapter(turningOff);
          rig.link(const [BleLinkState.disconnected]);
          if (state == turningOn) {
            rig.adapter(off);
            rig.adapter(turningOn);
          }
          expect(calls(rig, () => rig.connect('A')), isEmpty);
          expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
          if (state == turningOff) rig.adapter(off);
          rig.adapter(on);
          expect(waits(rig, const Duration(seconds: 2)), ['ble: connect A']);
        });
      });
    }

    test('with nothing waited for, that is for the phone to refuse', () {
      withRig((rig) {
        rig.adapter(turningOn);
        expect(calls(rig, () => rig.connect('A')), ['ble: connect A']);
      });
    });

    // The page has words for a wait without an error, but they are about iOS.
    test('Bluetooth switched off and on during an attempt is off until it is on',
        () {
      withRig((rig) {
        live(rig);
        rig.link(const [BleLinkState.disconnected]);
        final gate = rig.ble.connectGate = Completer<void>();
        rig.async.elapse(const Duration(seconds: 2));
        rig.link(const [BleLinkState.connecting]);
        rig.adapter(turningOff);
        rig.adapter(off);
        rig.adapter(turningOn);
        rig.link(const [BleLinkState.disconnected]);
        gate.completeError(needsRadio);
        rig.settle();
        expect(rig.conn.isAutoConnectArmed, isTrue);
        expect(rig.conn.lastErrorFor('A'), 'bluetooth_off');
      });
    });

    // Without the service Android freezes an app in the background, and the
    // radio coming on wakes nobody.
    group('and the foreground service with them', () {
      List<String> service(ConnectionRig rig, void Function() body) =>
          [for (final e in rig.during(body)) if (e.startsWith('service: ')) e];
      const hold = ConnectionController.radioHold;
      const second = Duration(seconds: 1);

      test('for ten minutes', () {
        withRig((rig) {
          expect(service(rig, () => live(rig)), ['service: start']);
          expect(
              service(rig, () {
                rig.adapter(turningOff);
                rig.link(const [BleLinkState.disconnected]);
                rig.adapter(off);
                rig.async.elapse(hold - second);
              }),
              isEmpty);
          expect(service(rig, () => rig.async.elapse(second)),
              ['service: stop']);
          expect(rig.conn.isAutoConnectArmed, isTrue, reason: 'still wanted');
          expect(
              service(rig, () {
                rig.adapter(on);
                rig.async.elapse(const Duration(seconds: 2));
                rig.link(const [BleLinkState.connecting]);
              }),
              ['service: start']);
        });
      });

      test('without a gap when the radio is back before that', () {
        withRig((rig) {
          switchedOff(rig);
          expect(
              service(rig, () {
                rig.async.elapse(hold - second);
                rig.adapter(on);
                rig.async.elapse(const Duration(seconds: 2));
                rig.link(const [
                  BleLinkState.connecting,
                  BleLinkState.connected,
                  BleLinkState.ready,
                ]);
                rig.async.elapse(hold);
              }),
              isEmpty);
        });
      });

      test('and it ends with the wait', () {
        for (final body in <void Function(ConnectionRig)>[
          (rig) => rig.conn.disconnect(),
          (rig) => rig.setAutoReconnect(false),
          (rig) => rig.connect('B'), // refused: Bluetooth is off
          (rig) {
            rig.ble.permission = false;
            rig.connect('A');
          },
        ]) {
          withRig((rig) {
            switchedOff(rig);
            expect(service(rig, () => body(rig)), ['service: stop']);
          });
        }
        withRig((rig) {
          switchedOff(rig);
          expect(service(rig, () => rig.connect('A')), isEmpty,
              reason: 'asked for again: it is still waited for');
        });
      });

      // The hold is about the unit that was lost, not about the next one.
      test('nor is it held for a unit that was never reached', () {
        withRig((rig) {
          switchedOff(rig);
          rig.adapter(on);
          rig.connect('B');
          expect(service(rig, () => rig.link(const [BleLinkState.connecting])),
              ['service: stop']);
        });
      });

      test('until the user taps stop, which ends the wait as well', () {
        withRig((rig) {
          switchedOff(rig);
          rig.stopsMonitoring();
          expect(rig.conn.isAutoConnectArmed, isFalse);
          rig.adapter(on);
          expect(waits(rig, const Duration(minutes: 5)), isEmpty);
        });
      });
    });
  });
}
