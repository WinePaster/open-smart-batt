// Is the unit that answered the one that was asked for? What
// ConnectionController does about it, pinned before that moved into a class of
// its own, LinkIdentity (design 0118, C2), and still asked of the controller.
//
// The rules themselves are in identity_verification_test, against a real
// database. This file adds what that one does not look at: what is written and
// when listeners hear of it, which of a connect's two ids is used where, and
// what one connect must not inherit from the one before. Found by breaking
// connection_controller.dart on purpose and looking at what stayed green.
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

import 'last_error_attribution_test.dart' show libSourcesWithoutComments;
import 'support/connection_rig.dart';

const _macA = 'AA:AA:AA:AA:AA:01';
const _macB = 'BB:BB:BB:BB:BB:02';
const _macX = 'CC:CC:CC:CC:CC:03';

SavedDevice _record(String id, {String? mac}) =>
    SavedDevice(id: id, alias: id, name: 'RCE-X', mac: mac);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a frame off a link we are not asking for', () {
    test('is written down once per run of them, under the unit we want', () {
      withRig((rig) {
        String line(String from) =>
            'telemetry from ${shortDeviceHash(from)} ignored: this link is '
            '${shortDeviceHash('B')} — the previous connection is still '
            'tearing down (FB-88) @B';
        List<String> frames(List<String> from) => rig.during(() {
              for (final id in from) {
                rig.frame(from: id);
              }
            });

        rig.connect('B');
        expect(frames(['A', 'A', 'A']), [line('A')]);
        expect(frames(['X', 'A']), [line('X'), line('A')],
            reason: 'another sender is another run');
        expect(frames(['B', 'A']), [line('A')],
            reason: 'a frame of our own ends the run');
        rig.connect('B');
        expect(frames(['A', 'A']), [line('A')], reason: 'so does a connect');
      });
    });

    test('does not answer the resume probe', () {
      withRig((rig) {
        List<String> probed({required String from}) => rig.during(() {
              rig.conn.onAppResumed();
              rig.frame(from: from);
              rig.async.elapse(ConnectionController.resumeProbeWindow);
            });

        rig.connect('B');
        rig.link(const [
          BleLinkState.connecting,
          BleLinkState.connected,
          BleLinkState.ready,
        ]);
        expect(probed(from: 'B'), isNot(contains('ble: disconnect')));
        expect(probed(from: 'A'), contains('ble: disconnect'));
      });
    });

    test('does not lend its class to the unit we want', () {
      withRig((rig) {
        rig.connect('B');
        rig.frame(from: 'A', deviceType: 0x22);
        rig.frame(from: 'B');
        expect(rig.conn.packLabel, ProductClass.unknown);
        rig.frame(from: 'B', deviceType: 0x22);
        expect(rig.conn.packLabel, ProductClass.powerBank);
      });
    });
  });

  group('the address on the wire', () {
    test('matches: nothing to tell anyone, frame after frame', () {
      withRig(saved: [_record('A', mac: _macA)], (rig) {
        rig.connect('A');
        expect(rig.during(() => rig.frame(from: 'A', mac: _macA)), ['notify'],
            reason: 'liveMac is new; that is what this one is for');
        expect(rig.conn.identityVerdict, IdentityVerdict.verified);
        expect(rig.during(() => rig.frame(from: 'A', mac: _macA)), isEmpty);
      });
    });

    test('is empty, there or on the record: nothing was said', () {
      withRig(saved: [_record('A', mac: _macA), _record('B', mac: '')], (rig) {
        rig.connect('A');
        rig.frame(from: 'A', mac: '');
        expect(rig.conn.identityVerdict, IdentityVerdict.unchecked);

        rig.connect('B');
        rig.frame(from: 'B', mac: _macX);
        expect(rig.conn.identityVerdict, IdentityVerdict.unchecked);
        expect(rig.conn.lastErrorUnattributed, isNull);
      });
    });

    test('is another unit\'s: a line, the error, the drop, and one notify', () {
      withRig(saved: [_record('SAVED', mac: _macA)], (rig) {
        rig.connect('NEW', requestedId: 'SAVED');
        rig.link(const [BleLinkState.connecting, BleLinkState.connected]);

        late List<String> events;
        final seen = rig.atEachNotify(
          () => (
            rig.conn.identityVerdict,
            rig.conn.lastErrorFor('SAVED'),
            rig.conn.lastErrorFor('NEW'),
          ),
          () => events =
              rig.during(() => rig.frame(from: 'NEW', mac: _macX)),
        );
        expect(events, [
          'identity mismatch: saved record says ${shortDeviceHash(_macA)}, '
              'wire says ${shortDeviceHash(_macX)} — dropping the link @SAVED',
          'ble: disconnect',
          'notify',
        ]);
        expect(seen, [(IdentityVerdict.mismatch, 'wrong_device', null)],
            reason: 'filed under the record the user asked for, and there '
                'already when listeners hear of it');
      });
    });

    test('is another unit\'s, and the drop itself fails: no more than that', () {
      withRig(saved: [_record('A', mac: _macA)], (rig) {
        rig.connect('A');
        rig.ble.disconnectError = StateError('gone');
        rig.frame(from: 'A', mac: _macX);
        expect(rig.conn.lastErrorFor('A'), 'wrong_device');
      });
    });
  });

  group('a connect does not inherit', () {
    test('the address the last one expected', () {
      withRig(
          saved: [_record('A', mac: _macA), _record('B', mac: _macB)], (rig) {
        rig.connect('A');
        rig.connect('B');
        rig.frame(from: 'B', mac: _macB);
        expect(rig.conn.identityVerdict, IdentityVerdict.verified);

        rig.connect('UNSAVED');
        rig.frame(from: 'UNSAVED', mac: _macX);
        expect(rig.conn.identityVerdict, IdentityVerdict.unchecked);
      });
    });

    test('the record the last one was for', () {
      withRig(
          saved: [_record('A', mac: _macA), _record('B', mac: _macB)], (rig) {
        rig.connect('NEW', requestedId: 'A');
        rig.connect('B');
        rig.frame(from: 'B', mac: _macX);
        expect(rig.conn.lastErrorFor('B'), 'wrong_device');
        expect(rig.conn.lastErrorFor('A'), isNull);
      });
    });

    test('the verdict, which is gone before listeners hear of the connect', () {
      withRig(saved: [_record('A', mac: _macA)], (rig) {
        rig.connect('A');
        rig.frame(from: 'A', mac: _macX);
        expect(rig.conn.identityVerdict, IdentityVerdict.mismatch);
        expect(
            rig.atEachNotify(
                () => rig.conn.identityVerdict, () => rig.connect('A')),
            [IdentityVerdict.unchecked]);
      });
    });

    test('a rebind the last one already used up', () {
      withRig(
          saved: [_record('A', mac: _macA), _record('B', mac: _macB)], (rig) {
        rig.connect('NEW-A', requestedId: 'A');
        rig.frame(from: 'NEW-A', mac: _macA);
        rig.connect('NEW-B', requestedId: 'B');
        rig.frame(from: 'NEW-B', mac: _macB);
        expect(rig.events.where((e) => e.startsWith('record: rebind ')),
            ['record: rebind A -> NEW-A', 'record: rebind B -> NEW-B']);
      });
    });
  });

  group('the record moves to the id that answered', () {
    /// The writes a matching frame off [dialled]'s link causes, on a connect
    /// for the record [requested] while the transport holds [held].
    List<String> moves(ConnectionRig rig,
        {required String dialled,
        required String requested,
        required String? held}) {
      rig.connect(dialled, requestedId: requested);
      rig.ble.held = held;
      return [
        for (final e in rig.during(() => rig.frame(from: dialled, mac: _macA)))
          if (e.startsWith('record: rebind ')) e.substring(15),
      ];
    }

    test('and the line about it comes first', () {
      withRig(saved: [_record('SAVED', mac: _macA)], (rig) {
        rig.connect('NEW', requestedId: 'SAVED');
        expect(
            rig.during(() => rig.frame(from: 'NEW', mac: _macA)).take(2), [
          'rebind: re-keying saved record ${shortDeviceHash('SAVED')} -> '
              '${shortDeviceHash('NEW')} (wire mac ${shortDeviceHash(_macA)} '
              'matched the stored one) @SAVED',
          'record: rebind SAVED -> NEW',
        ]);
      });
    });

    test('which is the one the transport holds, or else the one dialled', () {
      for (final (held, to) in [('HELD', 'HELD'), (null, 'NEW')]) {
        withRig(saved: [_record('SAVED', mac: _macA)], (rig) {
          expect(
              moves(rig, dialled: 'NEW', requested: 'SAVED', held: held),
              ['SAVED -> $to']);
        });
      }
    });

    test('but not onto its own id, nor when it was dialled by it', () {
      withRig(saved: [_record('SAVED', mac: _macA)], (rig) {
        expect(moves(rig, dialled: 'NEW', requested: 'SAVED', held: 'SAVED'),
            isEmpty);
        expect(moves(rig, dialled: 'SAVED', requested: 'SAVED', held: 'HELD'),
            isEmpty);
      });
    });

    test('and only a record that moved takes its self-check along', () {
      for (final refused in [false, true]) {
        withRig(saved: [_record('SAVED', mac: _macA)], (rig) {
          rig.conn.noteSelfCheckResult('SAVED', failed: true);
          rig.records.refuseRebind = refused;
          expect(moves(rig, dialled: 'NEW', requested: 'SAVED', held: 'NEW'),
              ['SAVED -> NEW']);
          expect(rig.conn.selfCheckFailedBefore('NEW'), !refused);
        });
      }
    });
  });

  test('nothing in lib/ but the controller uses LinkIdentity', () {
    // A second one would be a second opinion about the same link.
    expect({
      for (final e in libSourcesWithoutComments().entries)
        if (e.value.contains(RegExp('LinkIdentity|link_identity'))) e.key,
    }, {
      'lib/state/connection_controller.dart',
      'lib/state/link_identity.dart',
    });
  });
}
