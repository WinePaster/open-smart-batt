/// 2026-12-24 review — a PLAIN link drop during a mode-write flow is a lost
/// link, not "the target changed".
///
/// Binding each flow to its unit (ModeWriteTarget) must not swallow the
/// link-lost path: on `disconnected` the controller ends the session, and a
/// strict "is it still the same connection?" check made the watch throw
/// before it could see the missing reading. The user then got the generic
/// "the connection changed" copy instead of the link-lost copy — and after a
/// cut-off that copy carries the advice that matters (the pack may already be
/// cut off and stays so; reconnect and release, FB 2026.09.27/003).
///
/// These run through the real flow with a controller that handles a real
/// `disconnected` (session ended, live sample cleared), and nothing in them
/// uses an API newer than the flows themselves — they pass on the code before
/// the target binding existed, which is the point: same outcome, same copy.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/config/control_features.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/mode_write_harness.dart';

Finder _button(String label) =>
    find.byWidgetPredicate((w) => w is ControlButton && w.label == label);

/// A real drop: see [ModeWriteFakeBle.simulateDrop].
void _drop(ModeWriteFakeBle ble) => ble.simulateDrop();

Future<void> _untilSnack(WidgetTester tester) async {
  for (var i = 0; i < 120 && find.byType(SnackBar).evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 600));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  Future<(ModeWriteFakeBle, AppServices)> battery(WidgetTester tester,
      {required int mode}) async {
    final ble = ModeWriteFakeBle(
        deviceType: kSmartBatteryDeviceType, linkedId: 'AA')
      ..answerWrites = false
      ..pvlt = 12.8;
    final s = await pumpModeWriteHarness(tester,
        ble: ble,
        mode: mode,
        body: const BatteryControls(),
        controls: const ControlFeatures(cutOff: true, lock: true));
    // The link goes 100 ms after the read-back — after its answer has been
    // delivered, inside the watch window.
    ble.onWrite = (b) {
      if (hexOf(b) == modeRead) {
        Timer(const Duration(milliseconds: 100), () => _drop(ble));
      }
    };
    return (ble, s);
  }

  testWidgets('cut-off: drop during the watch ⇒ the cut-off link-lost copy',
      (tester) async {
    final (ble, s) = await battery(tester, mode: ReportedStatus.normal);
    await tester.tap(_button('Cut Off'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I understand — send it'));
    await tester.pump();
    await _untilSnack(tester);
    expect(find.textContaining("Couldn't confirm the cut-off"), findsOneWidget);
    expect(find.textContaining('stopped'), findsNothing);
    expect(ble.writes.map(hexOf), [authA8, authPoll, cutOffA8, modeRead]);
    final notes = await diagnosticNotes(tester, s);
    expect(notes.where((n) => n.startsWith('mode-write: result=')),
        ['mode-write: result=linkLost mode=02 writes=1 now=-']);
    expect(notes.where((n) => n.contains('target-changed')), isEmpty);
    expect(notes.where((n) => n.startsWith('write refused')), isEmpty);
    await stepFlow(tester);
  });

  testWidgets('復電: drop during the watch ⇒ the generic link-lost copy',
      (tester) async {
    final (ble, s) = await battery(tester, mode: ReportedStatus.cutOffActive);
    await tester.tap(_button('Restore Power'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pump();
    await _untilSnack(tester);
    expect(find.textContaining("Couldn't confirm Restore Power"),
        findsOneWidget);
    expect(ble.writes.map(hexOf), [authA8, authPoll, releaseA8, modeRead]);
    final notes = await diagnosticNotes(tester, s);
    expect(notes.where((n) => n.startsWith('mode-write: result=')),
        ['mode-write: result=linkLost mode=00 writes=1 now=-']);
    expect(notes.where((n) => n.contains('target-changed')), isEmpty);
    await stepFlow(tester);
  });

  testWidgets('self-check: drop during the watch ⇒ "still running", as before',
      (tester) async {
    final ble = ModeWriteFakeBle(
        deviceType: kSuperCapacitorDeviceType,
        dealerCode: '01680217',
        linkedId: 'AA')
      ..answerWith = CapacitorStatus.selfCheckStarting
      ..pvlt = 15.1;
    final s = await pumpModeWriteHarness(tester,
        ble: ble, mode: CapacitorStatus.healthy, body: const CapacitorControls());
    await tester.tap(_button('Check Capacitor'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I understand — start it'));
    await tester.pump();
    // Past the 2 s lead: the unit has entered self-check; then the link goes.
    await stepFlow(tester, times: 6);
    expect(ble.writes.where(isModeWrite), hasLength(1));
    _drop(ble);
    await _untilSnack(tester);
    expect(find.textContaining('has not reported normal yet'), findsOneWidget);
    expect(find.textContaining('stopped'), findsNothing);
    expect(s.connection.selfCheckRecordFor('AA'), isNull,
        reason: 'a check that never finished decides nothing');
    final notes = await diagnosticNotes(tester, s);
    expect(notes.where((n) => n.contains('target-changed')), isEmpty);
    await stepFlow(tester);
  });
}
