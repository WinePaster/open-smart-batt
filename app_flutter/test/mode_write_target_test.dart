/// 2026-12-24 review — every write of a mode-write flow is bound to the unit
/// it was confirmed for.
///
/// A flow is auth → `0x2A` read-back → 2 s lead → mode write → `0x23`
/// read-back → 3 s watch, repeated: up to six writes over ~20 s, and each
/// write used to go to whatever the primary link was at that moment. If the
/// primary changed part-way (another unit's page promoted itself, a
/// reconnect), the rest went to another unit and the result was reported
/// about the first.
///
/// Pinned here, from the transport up:
///   1. [BleService]: a write naming a unit that is not on the link is
///      refused — nothing written, one line logged; a write naming none is
///      unchanged;
///   2. [ConnectionController]: the same with a [ModeWriteTarget], which also
///      refuses after a reconnect to the SAME unit (a new session);
///   3. the flows (復電 and the capacitor's two): a change during the auth
///      lead sends no mode write, a change during the watch is never
///      reported as "done", and the user is told the action stopped.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/db_settle.dart';
import 'support/mode_write_harness.dart';

const _authPollHex = authPoll;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  group('BleService: the write path checks the unit', () {
    late ModeWriteFakeBle ble;
    late List<String> notes;
    late StreamSubscription<BlePacketEvent> sub;

    setUp(() {
      ble = ModeWriteFakeBle(
          deviceType: kSmartBatteryDeviceType, linkedId: 'BB');
      notes = <String>[];
      sub = ble.packets.listen((e) {
        if (e.note != null) notes.add(e.note!);
      });
    });
    tearDown(() async {
      await sub.cancel();
      await ble.dispose();
    });

    final calls = <String, Future<void> Function(BleService, String?)>{
      'switchMode': (b, id) =>
          b.switchMode(ModeArg.unlock, cb: 0xA8, pwSum: 0x1E4, expectDeviceId: id),
      'sendAuth': (b, id) =>
          b.sendAuth(cb: 0xA8, pwSum: 0x1E4, expectDeviceId: id),
      'modeReadBack': (b, id) => b.modeReadBack(expectDeviceId: id),
      'authReadBack': (b, id) => b.authReadBack(expectDeviceId: id),
    };

    for (final MapEntry(key: name, value: call) in calls.entries) {
      test('$name for another unit: refused, nothing written, one line',
          () async {
        await expectLater(call(ble, 'AA'), throwsA(isA<WriteTargetChanged>()));
        await Future<void>.delayed(Duration.zero);
        expect(ble.writes, isEmpty);
        expect(notes, ['write refused: target changed']);
      });

      test('$name for the linked unit, or naming none: written as before',
          () async {
        await call(ble, 'BB');
        await call(ble, null);
        expect(ble.writes, hasLength(2));
        expect(notes, isEmpty);
      });
    }
  });

  group('ConnectionController: a ModeWriteTarget', () {
    testWidgets('another unit on the link ⇒ refused and logged',
        (tester) async {
      final ble = ModeWriteFakeBle(
          deviceType: kSmartBatteryDeviceType, linkedId: 'AA');
      final s = await pumpModeWriteHarness(tester,
          ble: ble, mode: ReportedStatus.cutOffActive, body: const SizedBox());
      final target = s.connection.captureModeWriteTarget();
      expect(s.connection.isModeWriteTarget(target), isTrue);
      ble.linkedId = 'BB';
      expect(s.connection.isModeWriteTarget(target), isFalse);
      await expectLater(
          s.connection.switchMode(ModeArg.unlock,
              cb: 0xA8, pwSum: 0x1E4, target: target),
          throwsA(isA<WriteTargetChanged>()));
      await expectLater(s.connection.pollMode(target: target),
          throwsA(isA<WriteTargetChanged>()));
      expect(ble.writes, isEmpty);
      expect(await diagnosticNotes(tester, s, prefix: 'write refused'), [
        'write refused: target changed step=mode',
        'write refused: target changed step=mode-read',
      ]);
      // Without a target the call is what it always was: to the link as is.
      await s.connection.switchMode(ModeArg.unlock, cb: 0xA8, pwSum: 0x1E4);
      expect(ble.writes.map(hexOf), [releaseA8]);
    });

    testWidgets('a reconnect to the SAME unit is a different target',
        (tester) async {
      final ble = ModeWriteFakeBle(
          deviceType: kSmartBatteryDeviceType, linkedId: 'AA');
      final s = await pumpModeWriteHarness(tester,
          ble: ble, mode: ReportedStatus.cutOffActive, body: const SizedBox());
      final target = s.connection.captureModeWriteTarget();
      expect(target.sessionId, isNotNull);
      // What the controller does on `disconnected` then `ready` again
      // (`_session.end()` / `_session.begin(id)`), without the reconnect
      // machinery a real drop would also start.
      s.connection.session
        ..end()
        ..begin('AA');
      expect(s.connection.connectedDeviceId, 'AA');
      expect(s.connection.isModeWriteTarget(target), isFalse,
          reason: 'the auth the flow sent belonged to the dropped connection');
      await expectLater(
          s.connection.sendAuth(cb: 0xA8, pwSum: 0x1E4, target: target),
          throwsA(isA<WriteTargetChanged>()));
      expect(ble.writes, isEmpty);
      await settleDb(tester, s); // the refusal line's insert
    });
  });

  group('復電: the plan stops when the primary changes', () {
    Future<(ModeWriteFakeBle, AppServices)> online(WidgetTester tester) async {
      final ble = ModeWriteFakeBle(
          deviceType: kSmartBatteryDeviceType, linkedId: 'AA');
      final s = await pumpModeWriteHarness(tester,
          ble: ble,
          mode: ReportedStatus.cutOffActive,
          body: const BatteryControls());
      return (ble, s);
    }

    Future<void> press(WidgetTester tester) async {
      await tester.tap(find.byWidgetPredicate(
          (w) => w is ControlButton && w.label == 'Restore Power'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore'));
      await tester.pump();
    }

    Future<void> untilSnack(WidgetTester tester) async {
      for (var i = 0; i < 80 && find.byType(SnackBar).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 600));
      }
    }

    testWidgets('changed during the auth lead ⇒ no mode write at all',
        (tester) async {
      final (ble, s) = await online(tester);
      // Another unit becomes the primary while the 2 s lead runs.
      ble.onWrite = (b) {
        if (hexOf(b) == _authPollHex) ble.linkedId = 'BB';
      };
      await press(tester);
      await untilSnack(tester);
      expect(ble.writes.map(hexOf), [authA8, authPoll],
          reason: 'the mode write would have gone to the other unit');
      expect(find.textContaining('Restore Power stopped'), findsOneWidget);
      expect(find.textContaining('done'), findsNothing);
      final notes = await diagnosticNotes(tester, s);
      expect(notes, contains('write refused: target changed step=mode'));
      expect(notes,
          contains('mode-write: stopped mode=00 after=1 reason=target-changed'));
      await stepFlow(tester);
    });

    testWidgets('changed during the watch ⇒ never "done" about the other unit',
        (tester) async {
      final (ble, _) = await online(tester);
      ble.answerWrites = false; // unit A does not move
      // Right after the read-back the primary is unit B, which reports
      // normal — a reading that would have passed for A's success.
      ble.onWrite = (b) {
        if (hexOf(b) == modeRead) {
          ble.linkedId = 'BB';
          ble.emitMode(ReportedStatus.normal);
        }
      };
      await press(tester);
      await untilSnack(tester);
      expect(find.textContaining('Restore Power done'), findsNothing);
      expect(find.textContaining('Restore Power stopped'), findsOneWidget);
      expect(ble.writes.map(hexOf), [authA8, authPoll, releaseA8, modeRead],
          reason: 'no retry onto the other unit');
      await stepFlow(tester);
    });

    testWidgets('no change ⇒ the plan is exactly what it was', (tester) async {
      final (ble, _) = await online(tester);
      await press(tester);
      await untilSnack(tester);
      expect(ble.writes.map(hexOf), [authA8, authPoll, releaseA8, modeRead]);
      expect(find.textContaining('Restore Power done'), findsOneWidget);
      await stepFlow(tester);
    });
  });

  group('the capacitor flows are bound the same way', () {
    Future<ModeWriteFakeBle> online(WidgetTester tester, int mode) async {
      final ble = ModeWriteFakeBle(
          deviceType: kSuperCapacitorDeviceType,
          dealerCode: '01680217',
          linkedId: 'AA')
        ..answerWith = CapacitorStatus.selfCheckStarting;
      await pumpModeWriteHarness(tester,
          ble: ble, mode: mode, body: const CapacitorControls());
      ble.onWrite = (b) {
        if (hexOf(b) == _authPollHex) ble.linkedId = 'BB';
      };
      return ble;
    }

    Future<void> untilSnack(WidgetTester tester) async {
      for (var i = 0; i < 80 && find.byType(SnackBar).evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 600));
      }
    }

    testWidgets('self-check: changed during the auth lead ⇒ no 0x06',
        (tester) async {
      final ble = await online(tester, CapacitorStatus.healthy);
      await tester.tap(find.byWidgetPredicate(
          (w) => w is ControlButton && w.label == 'Check Capacitor'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I understand — start it'));
      await tester.pump();
      await untilSnack(tester);
      expect(ble.writes.map(hexOf), [authA8, authPoll]);
      expect(ble.writes.where(isModeWrite), isEmpty);
      expect(find.textContaining('Check Capacitor stopped'), findsOneWidget);
      await stepFlow(tester, times: 120);
    });

    testWidgets('restore: changed during the auth lead ⇒ no 0x05',
        (tester) async {
      final ble = await online(tester, CapacitorStatus.selfCheckFailedGen2);
      await tester.tap(find.byWidgetPredicate((w) =>
          w is ControlButton && w.label == 'Restore capacitor output'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore output'));
      await tester.pump();
      await untilSnack(tester);
      expect(ble.writes.map(hexOf), [authA8, authPoll]);
      expect(find.textContaining('Restore capacitor output stopped'),
          findsOneWidget);
      expect(find.textContaining('did not return to normal'), findsNothing,
          reason: 'a refusal is not "the unit did not respond"');
      await stepFlow(tester);
    });
  });
}
