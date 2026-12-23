/// 2026-12-24 review — the manual-auth dialog, the path a mode write takes
/// when the unit's dealer code (`0x27`) has not arrived yet.
///
/// Pinned here:
///   1. the path works end to end: dialog → credentials → the same four
///      frames the automatic path sends (until now only a layout test ever
///      opened this dialog);
///   2. the dead "send mode only, skip auth" switch is gone — turning it on
///      used to make Confirm close the dialog and send nothing, silently;
///   3. backing out of the dialog leaves a line in the diagnostic log;
///   4. the dialog names the action actually being sent. A black box is not
///      held to the 0168／0169 rule, so before its dealer code arrives its
///      斷電／上鎖 reach this dialog — which used to say 「復電」, "do not
///      re-lock" and 「確認解除」 while `0x02` / `0x01` went on the wire.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/config/control_features.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/mode_write_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late ModeWriteFakeBle ble;

  Future<AppServices> openManualDialog(WidgetTester tester) async {
    ble = ModeWriteFakeBle(
        deviceType: kSmartBatteryDeviceType, dealerCode: null);
    final s = await pumpModeWriteHarness(tester,
        ble: ble,
        mode: ReportedStatus.cutOffActive,
        body: const BatteryControls());
    await tester.tap(find.byWidgetPredicate(
        (w) => w is ControlButton && w.label == 'Restore Power'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore'));
    await tester.pumpAndSettle();
    return s;
  }

  testWidgets('no dealer code: credentials typed in ⇒ the release frames',
      (tester) async {
    await openManualDialog(tester);
    expect(find.text('Confirm Release'), findsOneWidget,
        reason: 'the manual dialog is open');
    await tester.tap(find.text('Advanced: My Code'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(
            TextField, 'cb (dealer code value, e.g. 168 or 0xA8)'),
        '0xA8');
    await tester.enterText(
        find.widgetWithText(
            TextField, 'pwSum (password checksum, e.g. 204 or 0xCC)'),
        '0x1E4');
    await tester.pump();
    // The dialog scrolls (design 0105 P5); bring the button on screen.
    await tester.ensureVisible(find.text('Confirm Release'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Release'));
    await tester.pump();
    await stepFlow(tester, times: 6);
    expect(ble.writes.map(hexOf), [authA8, authPoll, releaseA8, modeRead]);
    await stepFlow(tester);
  });

  testWidgets('the dialog has no "skip auth" switch', (tester) async {
    await openManualDialog(tester);
    expect(find.byType(Switch), findsNothing);
    expect(find.textContaining('skip auth'), findsNothing);
  });

  testWidgets('cancelling writes nothing and says so in the log',
      (tester) async {
    final s = await openManualDialog(tester);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(ble.writes, isEmpty);
    expect(await diagnosticNotes(tester, s, prefix: 'mode-write:'),
        ['mode-write: cancelled source=manual mode=00']);
  });

  group('the dialog names the action it sends (black box, no dealer code)', () {
    Future<void> openFor(WidgetTester tester,
        {required String button, required String risk}) async {
      ble = ModeWriteFakeBle(deviceType: kBlackBoxDeviceType, dealerCode: null);
      await pumpModeWriteHarness(tester,
          ble: ble,
          mode: ReportedStatus.normal,
          body: const BatteryControls(),
          controls: const ControlFeatures(cutOff: true, lock: true));
      await tester.tap(find.byWidgetPredicate(
          (w) => w is ControlButton && w.label == button));
      await tester.pumpAndSettle();
      await tester.tap(find.text(risk));
      await tester.pumpAndSettle();
    }

    /// Every text inside the open dialog.
    List<String> dialogTexts(WidgetTester tester) => [
          for (final t in tester.widgetList<Text>(find.descendant(
              of: find.byType(Dialog), matching: find.byType(Text))))
            t.data ?? '',
        ];

    Future<void> typeDefaultCodeAndConfirm(
        WidgetTester tester, String confirm) async {
      await tester.tap(find.text('Advanced: My Code'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(
              TextField, 'cb (dealer code value, e.g. 168 or 0xA8)'),
          '0xA8');
      await tester.enterText(
          find.widgetWithText(
              TextField, 'pwSum (password checksum, e.g. 204 or 0xCC)'),
          '0x1E4');
      await tester.pump();
      final button = find.descendant(
          of: find.byType(Dialog), matching: find.text(confirm));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      await stepFlow(tester, times: 6);
    }

    for (final (button, risk, title, frame) in [
      ('Lock', 'I understand — lock it', 'Send Lock Command', lockA8),
      ('Cut Off', 'I understand — send it', 'Send Cut-off Command', cutOffA8),
    ]) {
      testWidgets('$button: no restore-power wording, and the $button frame',
          (tester) async {
        await openFor(tester, button: button, risk: risk);
        final texts = dialogTexts(tester);
        expect(texts, contains(title));
        expect(texts, contains(risk), reason: 'the confirm button');
        for (final t in texts) {
          expect(t, isNot(contains('Restore')));
          expect(t.toLowerCase(), isNot(contains('release')));
          expect(t, isNot(contains('re-lock')));
        }
        await typeDefaultCodeAndConfirm(tester, risk);
        expect(ble.writes.map(hexOf), [authA8, authPoll, frame, modeRead]);
        await stepFlow(tester);
      });
    }

    testWidgets('復電 keeps its own copy', (tester) async {
      ble = ModeWriteFakeBle(deviceType: kBlackBoxDeviceType, dealerCode: null);
      await pumpModeWriteHarness(tester,
          ble: ble,
          mode: ReportedStatus.cutOffActive,
          body: const BatteryControls(),
          controls: const ControlFeatures(cutOff: true, lock: true));
      await tester.tap(find.byWidgetPredicate(
          (w) => w is ControlButton && w.label == 'Restore Power'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      final texts = dialogTexts(tester);
      expect(texts, containsAll(['Restore Power', 'Confirm Release']));
      expect(texts.any((t) => t.contains('do not re-lock')), isTrue);
    });
  });
}
