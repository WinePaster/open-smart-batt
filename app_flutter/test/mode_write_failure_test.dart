/// 2026-12-24 review (CONN-09) — a mode-write flow whose write FAILS.
///
/// `sendModeWithAuthPlan` has a `catch (e)` for a write that throws (the
/// transport refuses it, the GATT write errors): it shows the action's own
/// "failed" copy with the error, logs `mode-write: failed`, and stops. Every
/// other ending of the plan has a test (`cutoff_same_as_release_test`,
/// `mode_write_target_test`, `mode_write_link_drop_test`,
/// `mode_write_in_flight_test`, `mode_write_unknown_before_test`); this one
/// did not.
///
/// Pinned here, through the real 復電 button and flow:
///   1. the mode write throws ⇒ the failed copy names the error, one
///      `mode-write: failed` line, nothing sent after it (no read-back, no
///      retry), and no "done" / "couldn't confirm" copy;
///   2. the auth write throws ⇒ no mode write at all;
///   3. a failed flow releases the one-flow-per-unit lock, so the next press
///      runs a whole plan.
///
/// Only against the fake transport in `support/mode_write_harness.dart`.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/mode_write_harness.dart';

Finder _button(String label) =>
    find.byWidgetPredicate((w) => w is ControlButton && w.label == label);

bool _live(WidgetTester tester, String label) =>
    tester.widget<ControlButton>(_button(label)).onPressed != null;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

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
    await tester.tap(_button('Restore Power'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pump();
  }

  Future<void> untilSnack(WidgetTester tester) async {
    for (var i = 0; i < 80 && find.byType(SnackBar).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  /// Make the write whose hex is [hex] fail the way a refused GATT write
  /// does: recorded as attempted, then an exception out of the transport.
  /// The unit does not answer it (the fake answers a mode write before
  /// [ModeWriteFakeBle.onWrite] runs, so that is switched off).
  void failOn(ModeWriteFakeBle ble, String hex) {
    ble.answerWrites = false;
    ble.onWrite = (b) {
      if (hexOf(b) == hex) throw StateError('GATT write failed');
    };
  }

  testWidgets('the mode write throws ⇒ the failed copy, one log line, and '
      'nothing sent after it', (tester) async {
    final (ble, s) = await online(tester);
    failOn(ble, releaseA8);
    await press(tester);
    await untilSnack(tester);

    expect(find.text('Release failed: Bad state: GATT write failed'),
        findsOneWidget);
    expect(find.textContaining('done'), findsNothing);
    expect(find.textContaining("Couldn't confirm"), findsNothing);
    expect(ble.writes.map(hexOf), [authA8, authPoll, releaseA8],
        reason: 'no read-back and no retry after a write that failed');
    final notes = await diagnosticNotes(tester, s, prefix: 'mode-write: ');
    expect(notes, [
      'mode-write: start mode=00 before=02 creds=1 source=auto',
      'mode-write: send mode=00 cred=1/1 try=1',
      'mode-write: failed mode=00 after=1 '
          'error=Bad state: GATT write failed',
    ]);
    await stepFlow(tester);
    expect(ble.writes, hasLength(3), reason: 'and nothing later either');
  });

  testWidgets('the auth write throws ⇒ no mode write at all', (tester) async {
    final (ble, s) = await online(tester);
    failOn(ble, authA8);
    await press(tester);
    await untilSnack(tester);

    expect(find.text('Release failed: Bad state: GATT write failed'),
        findsOneWidget);
    expect(ble.writes.map(hexOf), [authA8],
        reason: 'a mode write without the auth that precedes it is the one '
            'shape the engineering app never sends');
    expect(
        await diagnosticNotes(tester, s, prefix: 'mode-write: failed'),
        hasLength(1));
    await stepFlow(tester);
    expect(ble.writes, hasLength(1));
  });

  testWidgets('a failed flow gives the unit back: the next press runs a '
      'whole plan', (tester) async {
    final (ble, s) = await online(tester);
    failOn(ble, releaseA8);
    await press(tester);
    await untilSnack(tester);
    await tester.pump();
    expect(s.connection.modeWriteInFlight('AA'), isFalse,
        reason: 'released in the flow\'s finally, failure included');
    expect(_live(tester, 'Restore Power'), isTrue);

    ble.onWrite = null;
    ble.answerWrites = true;
    ble.writes.clear();
    ScaffoldMessenger.of(tester.element(find.byType(BatteryControls)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    await press(tester);
    await untilSnack(tester);
    expect(ble.writes.map(hexOf), [authA8, authPoll, releaseA8, modeRead]);
    expect(find.textContaining('Restore Power done'), findsOneWidget);
    await stepFlow(tester);
  });
}
