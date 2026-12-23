/// 2026-12-24 review — one mode-write flow per unit at a time, and the gate
/// re-checked after the confirmation.
///
/// A plan runs for up to ~20 s (a capacitor's self-check for 40 s and more)
/// with nothing changing on screen for its first seconds, and the battery and
/// unclassified bodies had no in-flight lock at all: press again, confirm
/// again, and a second plan interleaved with the first on the same unit — on
/// OSB Pro a 斷電 and a 上鎖 could both be in flight. The capacitor had a lock,
/// but in its widget's State, which a rotation or a re-entered page rebuilt
/// without it.
///
/// Pinned here:
///   1. press twice + confirm twice ⇒ exactly one set of frames;
///   2. two taps in one frame ⇒ one confirmation (the action refuses, not
///      just the button);
///   3. every write button of the unit is off while a flow runs, and a
///      control area mounted mid-flow sees it too (battery and capacitor);
///   4. a gate that no longer passes after the confirmation sends nothing.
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

const _pro = ControlFeatures(cutOff: true, lock: true);

Finder _button(String label) =>
    find.byWidgetPredicate((w) => w is ControlButton && w.label == label);

bool _live(WidgetTester tester, String label) =>
    tester.widget<ControlButton>(_button(label)).onPressed != null;

/// A body that can be torn down and built again on demand — what a rotation
/// (the controls move to another subtree) or leaving and re-entering the page
/// does to its State.
class _Remountable extends StatelessWidget {
  const _Remountable(this.generation, this.build_);
  final ValueNotifier<int> generation;
  final Widget Function(Key key) build_;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
      valueListenable: generation,
      builder: (_, g, _) => build_(ValueKey(g)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  group('the marker', () {
    testWidgets('begin / end, per unit, and a second begin is refused',
        (tester) async {
      final ble = ModeWriteFakeBle(deviceType: kSmartBatteryDeviceType);
      final s = await pumpModeWriteHarness(tester,
          ble: ble, mode: ReportedStatus.normal, body: const SizedBox());
      final c = s.connection;
      var notified = 0;
      void onChange() => notified++;
      c.addListener(onChange);
      expect(c.modeWriteInFlight('AA'), isFalse);
      expect(c.beginModeWrite('AA'), isTrue);
      expect(c.modeWriteInFlight('AA'), isTrue);
      expect(c.modeWriteInFlight('BB'), isFalse);
      expect(c.beginModeWrite('AA'), isFalse);
      expect(c.beginModeWrite('BB'), isTrue);
      c.endModeWrite('AA');
      expect(c.modeWriteInFlight('AA'), isFalse);
      expect(c.modeWriteInFlight('BB'), isTrue);
      c.endModeWrite('BB');
      expect(notified, 4, reason: 'every real change, nothing else');
      c.removeListener(onChange);
    });
  });

  group('復電 on a battery', () {
    Future<(ModeWriteFakeBle, AppServices)> online(WidgetTester tester,
        {int mode = ReportedStatus.cutOffActive,
        Widget body = const BatteryControls(),
        ControlFeatures? controls}) async {
      final ble = ModeWriteFakeBle(deviceType: kSmartBatteryDeviceType)
        ..answerWrites = false; // the plan runs its whole course
      final s = await pumpModeWriteHarness(tester,
          ble: ble, mode: mode, body: body, controls: controls);
      return (ble, s);
    }

    Future<void> pressAndConfirm(WidgetTester tester) async {
      await tester.tap(_button('Restore Power'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // Only when a confirmation actually opened.
      if (find.text('Restore').evaluate().isNotEmpty) {
        await tester.tap(find.text('Restore'));
        await tester.pump();
      }
    }

    testWidgets('press twice + confirm twice ⇒ one set of frames',
        (tester) async {
      final (ble, _) = await online(tester);
      await pressAndConfirm(tester);
      await tester.pump(const Duration(milliseconds: 600)); // inside the lead
      await pressAndConfirm(tester);
      await stepFlow(tester);
      expect(ble.writes.map(hexOf), [
        authA8, authPoll,
        for (var i = 0; i < 3; i++) ...[releaseA8, modeRead],
      ]);
    });

    testWidgets('the action itself refuses a second entry, and logs it',
        (tester) async {
      final (_, s) = await online(tester);
      // Two calls before either has drawn anything — what two taps inside
      // one frame amount to. The button state cannot be the guard here.
      final ctx = tester.element(find.byType(BatteryControls));
      unawaited(releaseCutOff(ctx, s.telemetry));
      unawaited(releaseCutOff(ctx, s.telemetry));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(await diagnosticNotes(tester, s, prefix: 'mode-write: refused'),
          ['mode-write: refused reason=in-flight action=release-cut-off']);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('the button is off while the plan runs, and back after',
        (tester) async {
      final (_, s) = await online(tester);
      expect(_live(tester, 'Restore Power'), isTrue);
      await pressAndConfirm(tester);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_live(tester, 'Restore Power'), isFalse);
      expect(s.connection.modeWriteInFlight(null), isTrue);
      await stepFlow(tester);
      expect(_live(tester, 'Restore Power'), isTrue);
      expect(s.connection.modeWriteInFlight(null), isFalse);
    });

    testWidgets('a control area built mid-flow still sees it in flight',
        (tester) async {
      final generation = ValueNotifier<int>(0);
      addTearDown(generation.dispose);
      await online(tester,
          body: _Remountable(
              generation, (key) => BatteryControls(key: key)));
      await pressAndConfirm(tester);
      await tester.pump(const Duration(milliseconds: 600));
      generation.value++; // a new State, as after a rotation
      await tester.pump();
      expect(_live(tester, 'Restore Power'), isFalse);
      await stepFlow(tester);
      expect(_live(tester, 'Restore Power'), isTrue);
    });

    testWidgets('the unclassified body honours it too', (tester) async {
      await online(tester, body: const PackControls());
      await pressAndConfirm(tester);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_live(tester, 'Restore Power'), isFalse);
      await stepFlow(tester);
    });

    testWidgets('pack reports normal while the dialog is open ⇒ nothing sent',
        (tester) async {
      final (ble, _) = await online(tester);
      await tester.tap(_button('Restore Power'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        ble.emitMode(ReportedStatus.normal);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.tap(find.text('Restore'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(ble.writes, isEmpty);
      expect(find.textContaining('Restore Power was not sent'), findsOneWidget);
      await stepFlow(tester);
    });
  });

  group('斷電／上鎖 on OSB Pro', () {
    Future<ModeWriteFakeBle> online(WidgetTester tester) async {
      final ble = ModeWriteFakeBle(deviceType: kSmartBatteryDeviceType)
        ..answerWrites = false;
      await pumpModeWriteHarness(tester,
          ble: ble,
          mode: ReportedStatus.normal,
          body: const BatteryControls(),
          controls: _pro);
      return ble;
    }

    testWidgets('during a cut-off, 上鎖 cannot be started', (tester) async {
      final ble = await online(tester);
      expect(_live(tester, 'Lock'), isTrue);
      await tester.tap(_button('Cut Off'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I understand — send it'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(_live(tester, 'Lock'), isFalse);
      expect(_live(tester, 'Cut Off'), isFalse);
      await stepFlow(tester);
      expect(ble.writes.where(isModeWrite).map(hexOf).toSet(), {cutOffA8},
          reason: 'no lock frame was ever interleaved');
      expect(_live(tester, 'Lock'), isTrue);
    });

    testWidgets('pack leaves normal while the dialog is open ⇒ nothing sent',
        (tester) async {
      final ble = await online(tester);
      await tester.tap(_button('Lock'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        ble.emitMode(ReportedStatus.cutOffActive);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.tap(find.text('I understand — lock it'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(ble.writes, isEmpty);
      expect(find.textContaining('Lock was not sent'), findsOneWidget);
      await stepFlow(tester);
    });
  });

  group('the capacitor: the lock moved off the widget', () {
    Future<ModeWriteFakeBle> online(WidgetTester tester, Widget body,
        {int mode = CapacitorStatus.healthy}) async {
      // Silent: `0x23` stays healthy through the 8 s ack window, the stretch
      // the device-side `selfChecking` guard cannot cover.
      final ble = ModeWriteFakeBle(
          deviceType: kSuperCapacitorDeviceType, dealerCode: '01680217')
        ..answerWrites = false;
      await pumpModeWriteHarness(tester, ble: ble, mode: mode, body: body);
      return ble;
    }

    testWidgets('a control area built mid-check still sees it in flight',
        (tester) async {
      final generation = ValueNotifier<int>(0);
      addTearDown(generation.dispose);
      await online(tester,
          _Remountable(generation, (key) => CapacitorControls(key: key)));
      await tester.tap(_button('Check Capacitor'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I understand — start it'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(_live(tester, 'Check Capacitor'), isFalse);
      generation.value++;
      await tester.pump();
      expect(_live(tester, 'Check Capacitor'), isFalse,
          reason: 'the old lock lived in the State that was just replaced');
      await stepFlow(tester, times: 40);
      expect(_live(tester, 'Check Capacitor'), isTrue);
    });

    testWidgets('unit enters a check while the dialog is open ⇒ no 0x06',
        (tester) async {
      final ble = await online(tester, const CapacitorControls());
      await tester.tap(_button('Check Capacitor'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        ble.emitMode(CapacitorStatus.selfCheckStarting);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.tap(find.text('I understand — start it'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(ble.writes, isEmpty);
      expect(find.textContaining('Check Capacitor was not sent'),
          findsOneWidget);
      await stepFlow(tester);
    });

    testWidgets('unit recovers while the restore dialog is open ⇒ no 0x05',
        (tester) async {
      final ble = await online(tester, const CapacitorControls(),
          mode: CapacitorStatus.selfCheckFailedGen2);
      await tester.tap(_button('Restore capacitor output'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        ble.emitMode(CapacitorStatus.healthy);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.tap(find.text('Restore output'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(ble.writes, isEmpty);
      expect(find.textContaining('Restore capacitor output was not sent'),
          findsOneWidget);
      await stepFlow(tester);
    });
  });
}
