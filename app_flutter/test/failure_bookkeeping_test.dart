// What ConnectionController remembers about connections that failed, pinned
// before that bookkeeping moved into a class of its own, FailureLedger (design
// 0118, C1). Everything but the last group goes through the controller.
//
// Written by breaking connection_controller.dart on purpose, one rule at a
// time, and looking at what stayed green. The rules that were covered already
// are in setup_stall_test, stall_rearm_test, last_error_attribution_test and
// connection_failure_visibility_test; one is repeated here only where a table
// would have a hole without it.
//
// Two of the gaps were tests that looked as if they covered the rule:
// "lastErrorUnattributed is the NEWEST entry" compares two failures with the
// same code, and the scan in "a successful scan clears the RADIO error" throws
// on a test host.
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show
        BluetoothAdapterState,
        ErrorPlatform,
        FbpErrorCode,
        FlutterBluePlusException;
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/demo/demo.dart' show DemoKind;
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

import 'last_error_attribution_test.dart' show libSourcesWithoutComments;
import 'support/connection_rig.dart';

/// How a phone refuses a scan with Bluetooth off or not allowed: the plugin
/// passes the platform's exception on as it is, a sentence and no code.
final _scanRefused = PlatformException(
    code: 'startScan', message: 'Bluetooth must be turned on');

/// A scan before the user allowed Bluetooth: `permission_denied`, the radio's.
void _scanNotAllowed(ConnectionRig rig) {
  rig.ble.permission = false;
  rig.startScan();
  rig.ble.permission = true;
}

const _connecting = BleLinkState.connecting;
const _connected = BleLinkState.connected;
const _ready = BleLinkState.ready;
const _disconnecting = BleLinkState.disconnecting;
const _disconnected = BleLinkState.disconnected;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('which failure a reader gets', () {
    test('the newest one, for a unit and for the app', () {
      withRig((rig) {
        rig.connect('A');
        _scanNotAllowed(rig);
        rig.silent(3);
        expect(rig.conn.lastErrorFor('A'), 'gatt_setup_stalled');
        expect(rig.conn.lastErrorUnattributed, 'gatt_setup_stalled');

        // Replacing an entry makes it the newest again.
        _scanNotAllowed(rig);
        expect(rig.conn.lastErrorFor('A'), 'permission_denied');
        expect(rig.conn.lastErrorUnattributed, 'permission_denied');
      });
    });

    test('a connect clears its own unit\'s, before listeners hear of it', () {
      withRig((rig) {
        rig.connect('B', error: gattError);
        rig.connect('A', error: timedOut);
        expect(rig.conn.lastErrorFor('A'), 'device_unreachable');

        final seen = rig.atEachNotify(
          () => (rig.conn.lastErrorFor('A'), rig.conn.lastErrorFor('B')),
          () => rig.connect('A'),
        );
        expect(seen, [(null, 'connect_failed')],
            reason: 'one notify; the other unit\'s still holds');
      });
    });

    test('a connect clears the radio\'s once it is past both checks', () {
      withRig((rig) {
        rig.ble.permission = false;
        rig.startScan();
        rig.connect('A');
        expect(rig.conn.lastErrorFor('A'), 'permission_denied',
            reason: 'refused again');

        // Allowed by now, in the system settings. No scan in between.
        rig.ble.permission = true;
        rig.connect('A');
        expect(rig.conn.lastErrorFor('A'), isNull,
            reason: 'this is read as the result of the connect');
        expect(rig.conn.lastErrorFor('B'), isNull);
      });
    });

    test('a demo unit\'s connect does not: it checks neither', () {
      withRig((rig) {
        _scanNotAllowed(rig);
        rig.connect(DemoKind.battery.id);
        expect(rig.conn.lastErrorFor('A'), 'permission_denied');
      });
    });

    test('a failure with two names is found and cleared under both', () {
      withRig((rig) {
        rig.connect('NEW', requestedId: 'SAVED', error: gattError);
        expect(rig.conn.lastErrorFor('NEW'), 'connect_failed');
        expect(rig.conn.lastErrorFor('SAVED'), 'connect_failed');
        expect(rig.conn.lastErrorFor('OTHER'), isNull);

        rig.connect('SAVED');
        expect(rig.conn.lastErrorFor('NEW'), isNull);
        expect(rig.conn.lastErrorFor('SAVED'), isNull);
      });
    });

    test('a scan that works clears the radio\'s, and only that', () {
      withRig((rig) {
        rig.connect('A', error: gattError);
        _scanNotAllowed(rig);
        expect(rig.conn.lastErrorFor('B'), 'permission_denied');

        rig.startScan();
        expect(rig.conn.lastErrorFor('B'), isNull);
        expect(rig.conn.lastErrorFor('A'), 'connect_failed');
      });
    });

    test('a scan without permission is a failure of every unit\'s', () {
      withRig((rig) {
        rig.ble.permission = false;
        rig.startScan();
        expect(rig.conn.lastErrorFor('A'), 'permission_denied');
        expect(rig.conn.lastErrorFor('B'), 'permission_denied');
      });
    });

    for (final (state, code) in [
      (BluetoothAdapterState.off, 'bluetooth_off'),
      (BluetoothAdapterState.unavailable, 'bluetooth_off'),
      (BluetoothAdapterState.unauthorized, 'bluetooth_unauthorized'),
    ]) {
      test('so is one with the adapter ${state.name}, until it is on', () {
        withRig((rig) {
          rig.connect('B', error: gattError);
          rig.adapter(state);
          rig.startScan(error: _scanRefused);
          expect(rig.conn.lastErrorFor('A'), code);
          expect(rig.conn.lastErrorUnattributed, code);

          // A device page is open, so no scan starts that would clear it.
          rig.conn.setDetailVisible(true);
          rig.adapter(BluetoothAdapterState.turningOn);
          expect(rig.conn.lastErrorFor('A'), code, reason: 'not on yet');
          final seen = rig.atEachNotify(() => rig.conn.lastErrorFor('A'),
              () => rig.adapter(BluetoothAdapterState.on));
          expect(seen, [null],
              reason: 'the page asks again when it hears of it');
          expect(rig.conn.lastErrorFor('B'), 'connect_failed');
        });
      });
    }

    test('the adapter being on is no answer to a refused permission', () {
      withRig((rig) {
        _scanNotAllowed(rig);
        rig.conn.setDetailVisible(true);
        rig.adapter(BluetoothAdapterState.on);
        expect(rig.conn.lastErrorFor('A'), 'permission_denied');
      });
    });

    test('a scan that fails for any other reason is no failure of a unit', () {
      withRig((rig) {
        rig.adapter(BluetoothAdapterState.on);
        rig.connect('A', error: timedOut);
        rig.startScan(error: _scanRefused);
        expect(rig.conn.lastErrorFor('A'), 'device_unreachable');
        expect(rig.conn.lastErrorFor('B'), isNull);
        expect(rig.conn.lastErrorUnattributed, 'device_unreachable');
      });
    });

    test('whatever the reason, the scan list can tell until one starts', () {
      withRig((rig) {
        List<bool> toldBy(void Function() body) =>
            rig.atEachNotify(() => rig.conn.scanFailed, body);

        expect(rig.conn.scanFailed, isFalse);
        for (final fail in <void Function()>[
          () => rig.startScan(error: StateError('odd')),
          () => _scanNotAllowed(rig),
          () {
            rig.ble.permissionError = StateError('already asking');
            rig.startScan();
            rig.ble.permissionError = null;
          },
          () {
            rig.adapter(BluetoothAdapterState.off);
            rig.startScan(error: _scanRefused);
          },
        ]) {
          expect(toldBy(fail).last, isTrue);
          expect(toldBy(rig.startScan), [false]);
        }
        expect(toldBy(rig.startScan), isEmpty, reason: 'nothing changed');
      });
    });

    test('`ready` clears the unit\'s and the radio\'s, no other unit\'s', () {
      withRig((rig) {
        rig.connect('B', error: gattError);
        rig.connect('A', error: timedOut);
        _scanNotAllowed(rig);
        expect(rig.conn.lastErrorFor('OTHER'), 'permission_denied');

        // The unit that came up, not the one last asked for.
        rig.ble.held = 'B';
        rig.link(const [_connecting, _connected, _ready]);
        expect(rig.conn.lastErrorFor('B'), isNull);
        expect(rig.conn.lastErrorFor('OTHER'), isNull);
        expect(rig.conn.lastErrorFor('A'), 'device_unreachable');
      });
    });

    test('it prints as code@dialled←asked for', () {
      expect(const ConnectionError('c', deviceId: null).toString(), 'c');
      expect(const ConnectionError('c', deviceId: 'A').toString(), 'c@A');
      expect(
          const ConnectionError('c', deviceId: 'NEW', requestedId: 'SAVED')
              .toString(),
          'c@NEW←SAVED');
    });
  });

  group('whose run it is', () {
    test('the unit that was dialled, and the record it was dialled for', () {
      withRig((rig) {
        void expectRun({required int unreached, required int silent}) {
          for (final id in ['NEW', 'SAVED']) {
            expect(rig.conn.reachFailuresFor(id), unreached, reason: id);
            expect(rig.conn.isUnreachableRunFor(id), unreached == 3,
                reason: id);
            expect(rig.conn.setupFailuresFor(id), silent, reason: id);
            expect(rig.conn.isSetupStalledFor(id), silent == 3, reason: id);
          }
        }

        for (var i = 1; i <= 3; i++) {
          rig.connect('NEW', requestedId: 'SAVED', error: timedOut);
          expectRun(unreached: i, silent: 0);
        }
        for (var i = 1; i <= 3; i++) {
          rig.silent();
          expectRun(unreached: 3, silent: i);
        }
      });
    });

    test('nobody else\'s, and not a caller\'s that names no unit', () {
      withRig((rig) {
        for (var i = 0; i < 3; i++) {
          rig.connect('A', error: timedOut);
        }
        rig.silent(3);
        for (final id in ['B', null]) {
          expect(rig.conn.setupFailuresFor(id), 0, reason: '$id');
          expect(rig.conn.isSetupStalledFor(id), isFalse, reason: '$id');
          expect(rig.conn.reachFailuresFor(id), 0, reason: '$id');
          expect(rig.conn.isUnreachableRunFor(id), isFalse, reason: '$id');
        }
      });
    });

    test('dialling the unit directly keeps the count, not the record', () {
      withRig((rig) {
        rig.connect('NEW', requestedId: 'SAVED');
        rig.silent(2);
        rig.connect('NEW');
        expect(rig.conn.setupFailuresFor('NEW'), 2);
        expect(rig.conn.setupFailuresFor('SAVED'), 0);
      });
    });

    test('another unit starts from nothing, and the run is then its', () {
      withRig((rig) {
        rig.connect('A', error: timedOut);
        rig.connect('A');
        rig.silent();
        expect(rig.conn.reachFailuresFor('A'), 1);
        expect(rig.conn.setupFailuresFor('A'), 1);

        rig.connect('B');
        expect(rig.conn.reachFailuresFor('B'), 0);
        expect(rig.conn.setupFailuresFor('B'), 0);
        rig.silent();
        expect(rig.conn.setupFailuresFor('B'), 1);
        expect(rig.conn.setupFailuresFor('A'), 0);
      });
    });

    test('`ready` empties the run; the unit still owns the next one', () {
      withRig((rig) {
        rig.connect('A', error: timedOut);
        rig.connect('A');
        rig.silent();
        rig.link(const [_connecting, _connected, _ready]);
        expect(rig.conn.reachFailuresFor('A'), 0);
        expect(rig.conn.setupFailuresFor('A'), 0);

        // The link drops and a retry of our own comes up silent.
        rig.link(const [_disconnected]);
        rig.silent();
        expect(rig.conn.setupFailuresFor('A'), 1);
      });
    });

    test('the readers without a unit report the same run', () {
      withRig((rig) {
        List<Object> now() => [
              rig.conn.reachFailuresUnattributed,
              rig.conn.isUnreachableRunUnattributed,
              rig.conn.setupFailuresUnattributed,
              rig.conn.isSetupStalledUnattributed,
            ];
        final seen = <List<Object>>[];
        for (var i = 0; i < 3; i++) {
          rig.connect('A', error: timedOut);
          seen.add(now());
        }
        rig.connect('A');
        for (var i = 0; i < 3; i++) {
          rig.silent();
          seen.add(now());
        }
        expect(seen, [
          [1, false, 0, false],
          [2, false, 0, false],
          [3, true, 0, false],
          [3, true, 1, false],
          [3, true, 2, false],
          [3, true, 3, true],
        ]);
      });
    });
  });

  group('what counts as a setup failure', () {
    for (final (what, states, count) in [
      ('came up, said nothing, went', [_connecting, _connected, _disconnected], 1),
      ('never came up', [_connecting, _disconnected], 0),
      ('reached `ready`', [_connecting, _connected, _ready, _disconnected], 0),
      (
        'we ended it',
        [_connecting, _connected, _disconnecting, _disconnected],
        0
      ),
      (
        'the attempt before it came up, this one did not',
        [_connecting, _connected, _connecting, _disconnected],
        0
      ),
      (
        'we ended the attempt before it, not this one',
        [
          _connecting, _connected, _disconnecting, //
          _connecting, _connected, _disconnected,
        ],
        1
      ),
      (
        'the same, and the new link shows up without `connecting`',
        [
          _connecting, _connected, _disconnecting, _disconnected, //
          _connected, _disconnected,
        ],
        1
      ),
      (
        'one drop, reported twice',
        [_connecting, _connected, _disconnected, _disconnected],
        1
      ),
    ]) {
      test('$what: $count', () {
        withRig((rig) {
          rig.connect('A');
          rig.link(states);
          expect(rig.conn.setupFailuresFor('A'), count);
        });
      });
    }
  });

  group('forgetting a unit', () {
    test('drops its failure and its run, then tells listeners once', () {
      withRig((rig) {
        for (var i = 0; i < 3; i++) {
          rig.connect('A', error: timedOut);
        }
        rig.connect('A');
        rig.silent(3);
        expect(rig.conn.lastErrorFor('A'), 'gatt_setup_stalled');

        final seen = rig.atEachNotify(
          () => [
            rig.conn.lastErrorUnattributed,
            rig.conn.setupFailuresUnattributed,
            rig.conn.isSetupStalledUnattributed,
            rig.conn.reachFailuresUnattributed,
            rig.conn.isUnreachableRunUnattributed,
          ],
          () => rig.conn.forgetDevice('A'),
        );
        expect(seen, [
          [null, 0, false, 0, false],
        ]);
        expect(rig.during(() => rig.conn.forgetDevice('A')), isEmpty,
            reason: 'nothing was left to forget, so nothing changed');
      });
    });

    test('works by either of its names', () {
      withRig((rig) {
        rig.connect('NEW', requestedId: 'SAVED');
        rig.silent();
        rig.conn.forgetDevice('SAVED');

        // A retry still under way comes up silent: no longer this unit's run.
        rig.silent();
        expect(rig.conn.setupFailuresFor('NEW'), 0);
        expect(rig.conn.setupFailuresFor('SAVED'), 0);
      });
    });

    test('drops a failure left behind by an earlier unit, not the run', () {
      withRig((rig) {
        rig.connect('A', error: timedOut);
        rig.connect('B');
        rig.silent(2);

        expect(rig.during(() => rig.conn.forgetDevice('A')), ['notify']);
        expect(rig.conn.lastErrorFor('A'), isNull);
        expect(rig.conn.setupFailuresFor('B'), 2);
      });
    });
  });

  group('what a connect files, and when listeners hear of it', () {
    List<(String?, int)> seenDuring(ConnectionRig rig, void Function() body) =>
        rig.atEachNotify(
            () =>
                (rig.conn.lastErrorFor('A'), rig.conn.reachFailuresFor('A')),
            body);

    test('it failed: the code and the count are both there', () {
      withRig((rig) {
        expect(seenDuring(rig, () => rig.connect('A', error: timedOut)), [
          (null, 0),
          ('device_unreachable', 1),
        ]);
      });
    });

    for (final (what, refuse, line, code) in [
      (
        'no permission',
        (ConnectionRig rig) => rig.ble.permission = false,
        'permission denied',
        'permission_denied',
      ),
      (
        'the radio is off',
        (ConnectionRig rig) => rig.adapter(BluetoothAdapterState.off),
        'bluetooth_off',
        'bluetooth_off',
      ),
    ]) {
      test('$what: refused before the transport, and not counted', () {
        withRig((rig) {
          refuse(rig);
          late List<String> events;
          final seen = seenDuring(
              rig, () => events = rig.during(() => rig.connect('A')));
          expect(seen, [(null, 0), (code, 0)]);
          expect(events, [
            'notify',
            'connect → ${shortDeviceHash('A')} @A',
            'connect aborted: $line @A',
            'notify',
          ]);
        });
      });
    }

    for (final (what, error, code) in [
      (
        'we withdrew it ourselves: no failure',
        BleService.supersededConnectError(),
        null,
      ),
      (
        'the radio went off meanwhile: a failure',
        FlutterBluePlusException(ErrorPlatform.fbp, 'connect',
            FbpErrorCode.adapterIsOff.index, 'off'),
        'bluetooth_off',
      ),
    ]) {
      test('$what, and not counted', () {
        withRig((rig) {
          late List<String> events;
          final seen = seenDuring(
              rig,
              () => events =
                  rig.during(() => rig.connect('A', error: error)));
          expect(seen, [(null, 0), (code, 0)]);
          expect(events, [
            'notify',
            'connect → ${shortDeviceHash('A')} @A',
            'ble: connect A',
            'connect error: $error @A',
            'notify',
          ]);
        });
      });
    }

    test('what iOS answers for an id it no longer knows counts too', () {
      final code = ConnectionController.connectFailureError(
          adapter: BluetoothAdapterState.on, isIOS: true, error: gattError);
      expect(code, 'device_stale');
      expect(ConnectionController.kReachFailureCodes, contains(code));
    });
  });

  group('what is written when a link that never got to `ready` goes', () {
    test('by our own doing: that it was not counted', () {
      withRig((rig) {
        rig.connect('A');
        rig.silent();
        rig.link(const [_connecting, _connected, _disconnecting]);
        expect(rig.during(() => rig.link(const [_disconnected])), [
          'link: disconnected @A',
          startsWith('class-resolve: ready=never '),
          'setup failure not counted: this drop was ours (count stays 1) @A',
          'notify',
        ]);
      });
    });

    test('for the third time in a row: that we stopped, and we have', () {
      withRig((rig) {
        rig.connect('A');
        rig.silent(2);
        expect(rig.conn.isRetrying, isTrue);
        rig.link(const [_connecting, _connected]);

        late List<String> events;
        final seen = rig.atEachNotify(
          () => (rig.conn.isRetrying, rig.conn.lastErrorFor('A')),
          () => events = rig.during(() => rig.link(const [_disconnected])),
        );
        expect(events, [
          'link: disconnected @A',
          startsWith('class-resolve: ready=never '),
          'gatt setup stalled: 3 consecutive connections reached `connected` '
              'but never `ready` — auto-reconnect stopped @A',
          'notify',
        ]);
        expect(seen, [(false, 'gatt_setup_stalled')],
            reason: 'the retry the second drop armed is withdrawn too');
      });
    });
  });

  /// The units dialled while [body] ran.
  List<String> dialled(ConnectionRig rig, void Function() body) => [
        for (final e in rig.during(body))
          if (e.startsWith('ble: connect ')) e.substring(13),
      ];

  void stall(ConnectionRig rig, String id, {String? requestedId}) {
    rig.connect(id, requestedId: requestedId);
    rig.silent(3);
  }

  group('what giving up files, and under which unit', () {
    void expectOnlyA(ConnectionRig rig, String code) {
      expect(rig.conn.lastErrorFor('A'), code);
      expect(rig.conn.lastErrorFor('B'), isNull);
    }

    test('five retries went by: that, and the service held for them stops', () {
      withRig((rig) {
        rig.connect('A');
        rig.link(const [_connecting, _connected, _ready]);
        rig.ble.connectError = timedOut;
        final events = rig.during(() {
          rig.link(const [_disconnected]);
          rig.async.elapse(const Duration(minutes: 5));
        });
        expect(events.where((e) => e == 'ble: connect A'),
            hasLength(ConnectionController.maxReconnectAttempts));
        expect(events.where((e) => e.startsWith('service: ')),
            ['service: stop']);
        expect(events.last, 'notify');
        expectOnlyA(rig, 'reconnect_exhausted');
      });
    });

    test('the OS never found the unit it was handed', () {
      withRig((rig) {
        rig.connect('A');
        rig.conn.armAutoConnect();
        rig.async.elapse(ConnectionController.autoConnectWatchdog);
        expectOnlyA(rig, 'autoconnect_timeout');
      });
    });

    test('the OS would not take it: why, and we retry instead', () {
      withRig((rig) {
        rig.adapter(BluetoothAdapterState.on);
        rig.connect('A');
        rig.ble.connectError = gattError;
        rig.during(rig.conn.armAutoConnect);
        expectOnlyA(rig, 'connect_failed');
        expect(rig.conn.isRetrying, isTrue);
      });
    });

    test('the OS would not take a unit that has stalled: no retry', () {
      withRig((rig) {
        stall(rig, 'A');
        rig.ble.connectError = gattError;
        rig.during(rig.conn.armAutoConnect);
        expectOnlyA(rig, 'connect_failed');
        expect(rig.conn.isRetrying, isFalse);
      });
    });
  });

  group('the one automatic attempt a stalled unit gets', () {
    test('only a stalled one does', () {
      withRig((rig) {
        rig.connect('A');
        rig.silent(2);
        expect(dialled(rig, () => rig.conn.logAppLifecycle('resumed')), isEmpty,
            reason: 'two silent rounds; the ordinary retry is still under way');
      });
    });

    test('a refusal does not use it up', () {
      withRig((rig) {
        void resume() => rig.conn.logAppLifecycle('resumed');
        stall(rig, 'A');

        rig.setAutoReconnect(false);
        expect(dialled(rig, resume), isEmpty, reason: 'the setting is off');
        rig.setAutoReconnect(true);

        rig.link(const [_connecting]);
        expect(dialled(rig, resume), isEmpty, reason: 'a link is coming up');
        rig.link(const [_disconnected]);

        rig.during(() => rig.conn.disconnect());
        expect(dialled(rig, resume), isEmpty, reason: 'the user let go');
        rig.connect('A');

        expect(dialled(rig, resume), ['A'], reason: 'it is still there');
        expect(dialled(rig, resume), isEmpty, reason: 'and now it is not');
      });
    });

    test('another unit that stalls has its own', () {
      withRig((rig) {
        stall(rig, 'A');
        expect(dialled(rig, () => rig.conn.logAppLifecycle('resumed')), ['A']);
        stall(rig, 'B');
        expect(dialled(rig, () => rig.conn.logAppLifecycle('resumed')), ['B']);
      });
    });

    test('`ready` gives it back', () {
      withRig((rig) {
        stall(rig, 'A');
        expect(dialled(rig, () => rig.conn.logAppLifecycle('resumed')), ['A']);
        rig.link(const [_connecting, _connected, _ready, _disconnected]);
        stall(rig, 'A');
        expect(dialled(rig, () => rig.conn.logAppLifecycle('resumed')), ['A']);
      });
    });

    test('a scan that sees the unit under its record\'s id spends it', () {
      withRig((rig) {
        stall(rig, 'NEW', requestedId: 'SAVED');
        expect(dialled(rig, () => rig.scanSees(['OTHER'])), isEmpty);
        expect(dialled(rig, () => rig.scanSees(['SAVED'])), ['NEW']);
      });
    });

    test('on resume it comes between the app line and the window line', () {
      withRig((rig) {
        stall(rig, 'A');
        rig.conn.logAppLifecycle('paused');
        expect(rig.during(() => rig.conn.logAppLifecycle('resumed')), [
          'app resumed @null',
          'stall retry armed: reason=resumed (failures stay 3) @A',
          'notify',
          'connect → ${shortDeviceHash('A')} (auto: stall-rearm/resumed) @A',
          startsWith('bg-window: '),
          'notify',
          'ble: connect A',
        ]);
      });
    });
  });

  // What used to follow from these being private fields of the controller. The
  // ledger answers without asking whose failure it is, which is what FB-86 was.
  group('the ledger stays behind the controller', () {
    test('nothing else in lib/ uses it', () {
      expect({
        for (final e in libSourcesWithoutComments().entries)
          if (e.value.contains(RegExp('FailureLedger|failure_ledger'))) e.key,
      }, {
        'lib/state/connection_controller.dart',
        'lib/state/failure_ledger.dart',
      });
    });

    test('an error gets in by one door, where its code can be seen', () {
      // give_up_visibility_test reads the codes off the controller's
      // `_setError('…')` calls; one filed past that would have no copy on
      // screen and nothing to say so.
      final src = libSourcesWithoutComments();
      final controller = src['lib/state/connection_controller.dart']!;
      expect('_failures.setError('.allMatches(controller), hasLength(1),
          reason: 'the body of `_setError`');
      expect(controller, isNot(contains(RegExp(r'_setError\([^;]*toString'))),
          reason: 'an exception\'s own text is a code no screen knows');
      expect('setError('.allMatches(src['lib/state/failure_ledger.dart']!),
          hasLength(1),
          reason: 'its declaration; the ledger files nothing by itself');
    });
  });
}
