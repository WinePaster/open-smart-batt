/// 2026-12-24 review — a 復電 pressed before the pack's first `0x23` reading.
///
/// `releaseActionEnabled(null)` is true on purpose (never refuse the way back
/// on a pack we cannot read), so this path is real: right after connecting,
/// or on a unit that does not stream `0x23` on its own. The first reading is
/// then the one our own read-back provokes, and it used to count as success
/// whatever it said.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/mode_write_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  Future<ModeWriteFakeBle> pressRestore(WidgetTester tester) async {
    final ble = ModeWriteFakeBle(deviceType: kSmartBatteryDeviceType);
    await pumpModeWriteHarness(tester,
        ble: ble, mode: null, body: const BatteryControls());
    await tester.tap(find.byWidgetPredicate(
        (w) => w is ControlButton && w.label == 'Restore Power'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pump();
    return ble;
  }

  /// Pump until a snack bar shows, without overshooting its lifetime.
  Future<void> untilSnack(WidgetTester tester) async {
    for (var i = 0; i < 80 && find.byType(SnackBar).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 600));
    }
  }

  testWidgets('still cut off: not "done", and the retries go out',
      (tester) async {
    final ble = await pressRestore(tester);
    // The pack is cut off and ignores the write; it says so only when asked.
    ble.answerWrites = false;
    ble.primeMode(ReportedStatus.cutOffActive);
    await untilSnack(tester);
    expect(find.textContaining('Restore Power done'), findsNothing);
    expect(find.textContaining('sent 3×'), findsOneWidget);
    expect(ble.writes.where(isModeWrite).length, 3,
        reason: 'the plan retried instead of stopping at the first reading');
    await stepFlow(tester);
  });

  testWidgets('released: the first reading is normal ⇒ done, one write',
      (tester) async {
    final ble = await pressRestore(tester);
    await untilSnack(tester);
    expect(find.textContaining('Restore Power done'), findsOneWidget);
    expect(ble.writes.where(isModeWrite).length, 1);
    await stepFlow(tester);
  });
}
