// The home grid and the telemetry rate (2026-12-24 review, HOME-03).
//
// `TelemetryController` notifies on EVERY decoded frame. The home tiles
// `watch` it, and the home page sits in the shell's IndexedStack, which builds
// and lays out its hidden children; a route pushed over the shell keeps the
// shell's state too. So with a unit connected the home tiles rebuilt at
// telemetry rate behind 設定 / 裝置 / 歷史, and behind the device page — a page
// that draws the same data itself.
//
//   V  — home showing: every frame still rebuilds the live tiles (the control:
//        the counter can see a rebuild at all) and the value follows.
//   H1 — another tab selected: N frames build no home tile; back on 主頁 the
//        first frame already shows the latest value.
//   H2 — a page pushed over the shell: N frames build no home tile; on the
//        first frame of the pop the grid already shows the latest value.
//   H3 — a dialog is not a covering page: behind its scrim the grid stays
//        live.
//   H4 — what does not come from samples still arrives while hidden: a
//        disconnect on another tab is what the grid shows on return.
//
// Builds are counted with the framework's own rebuild hook, as
// `history_rebuild_test.dart` does. The tile widgets are private, so they are
// matched by type name.
//
// CLEAN-ROOM: assertions derive from this project's own source and the review.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/ui/devices/device_detail_page.dart';
import 'package:open_smart_batt/ui/home/home_page.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/landscape_harness.dart';

const _bat = 'AA:BB:CC:DD:EE:01';

/// The three home widgets that read live telemetry.
const _tileTypes = {'_DeviceTile', '_LiveReading', '_ModuleTile'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  var tileBuilds = 0;
  void installCounter() {
    debugOnRebuildDirtyWidget = (element, _) {
      if (_tileTypes.contains(element.widget.runtimeType.toString())) {
        tileBuilds++;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
  }

  Future<LandscapeFakeBle> liveShell(WidgetTester tester) async {
    setWindow(tester, Win.portrait.size);
    final ble = LandscapeFakeBle();
    final s = await makeHarnessServices(
      tester,
      devices: [kHarnessDevices.first],
      ble: ble,
    );
    await pumpShell(tester, s);
    await linkWithTelemetry(tester, s, _bat, kTypeBattery);
    // linkWithTelemetry's last frame is 13.18 + 5 × 0.01.
    expect(find.text('13.23'), findsWidgets,
        reason: 'precondition: the home grid shows the live unit');
    return ble;
  }

  /// One frame at [pvlt], pumped like a real arrival.
  Future<void> frame(WidgetTester tester, LandscapeFakeBle ble, double pvlt) async {
    ble.emit(TelemetrySample(
      timestamp: DateTime.now(),
      deviceId: _bat,
      deviceType: kTypeBattery,
      pvlt: pvlt,
      svlt: 12.64,
      temperatureC: 25,
      current: 0.0,
      dvol: const [3.299, 3.292, 3.296, 3.293],
      mode: 0,
    ));
    await tester.pump();
  }

  NavigatorState nav(WidgetTester t) =>
      t.state<NavigatorState>(find.byType(Navigator).first);

  testWidgets('V: with home showing, every frame rebuilds the live tiles',
      (tester) async {
    final ble = await liveShell(tester);
    installCounter();
    tileBuilds = 0;
    for (var i = 0; i < 3; i++) {
      await frame(tester, ble, 12.10 + i * 0.01);
    }
    expect(tileBuilds, greaterThanOrEqualTo(3),
        reason: 'control: the counter sees the tiles rebuild per frame');
    expect(find.text('12.12'), findsWidgets);
  });

  testWidgets('H1: on another tab, frames build no home tile; coming back '
      'shows the latest value at once', (tester) async {
    final ble = await liveShell(tester);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await settleHarness(tester);

    installCounter();
    tileBuilds = 0;
    for (var i = 0; i < 5; i++) {
      await frame(tester, ble, 12.30 + i * 0.01);
    }
    expect(tileBuilds, 0,
        reason: 'home is not the selected tab; its tiles must not rebuild '
            'at telemetry rate behind Settings');

    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    await tester.pump();
    expect(find.text('12.34'), findsWidgets,
        reason: 'the first frame back on home shows the latest value');
    expect(find.text('13.23'), findsNothing, reason: 'no stale value');
    // Four live tile widgets (device card, its reading, two module tiles):
    // each is rebuilt once on return, not once per held frame.
    expect(tileBuilds, inInclusiveRange(1, 4));
  });

  testWidgets('H2: under a pushed page, frames build no home tile; the pop '
      'shows the latest value from its first frame', (tester) async {
    final ble = await liveShell(tester);
    unawaited(nav(tester).push(MaterialPageRoute<void>(
        builder: (_) => const DeviceDetailPage(deviceId: _bat))));
    await settleHarness(tester);
    expect(find.byType(HomePage), findsNothing,
        reason: 'precondition: the pushed page covers the shell');

    installCounter();
    tileBuilds = 0;
    for (var i = 0; i < 5; i++) {
      await frame(tester, ble, 12.50 + i * 0.01);
    }
    expect(tileBuilds, 0,
        reason: 'the shell is covered; its home tiles must not rebuild at '
            'telemetry rate under the device page');

    nav(tester).pop();
    await tester.pump();
    expect(find.byType(HomePage), findsOneWidget,
        reason: 'the pop has started: the grid is on stage again');
    expect(find.text('12.54'), findsWidgets,
        reason: 'the first frame of the pop shows the latest value');
    expect(find.text('13.23'), findsNothing, reason: 'no stale value');
    expect(tileBuilds, inInclusiveRange(1, 4));
    await settleHarness(tester);
  });

  testWidgets('H3: behind a dialog the grid stays live', (tester) async {
    final ble = await liveShell(tester);
    unawaited(showDialog<void>(
      context: tester.element(find.byType(HomePage)),
      builder: (_) => const AlertDialog(content: Text('dialog')),
    ));
    await settleHarness(tester);
    expect(find.text('dialog'), findsOneWidget);

    installCounter();
    tileBuilds = 0;
    for (var i = 0; i < 3; i++) {
      await frame(tester, ble, 12.70 + i * 0.01);
    }
    expect(tileBuilds, greaterThanOrEqualTo(3),
        reason: 'a dialog does not cover the grid; it keeps updating');
    expect(find.text('12.72'), findsWidgets);
  });

  testWidgets('H4: a disconnect while on another tab shows on return',
      (tester) async {
    await liveShell(tester);
    expect(find.text('LIVE'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await settleHarness(tester);

    final s = tester
        .element(find.byType(Navigator).first)
        .read<ConnectionController>();
    await tester.runAsync(s.disconnect);
    await settleHarness(tester);

    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    await tester.pump();
    expect(find.text('LIVE'), findsNothing,
        reason: 'the device card is offline on the first frame back');
    expect(find.text('13.23'), findsNothing,
        reason: 'no live reading survives the disconnect');
    await settleHarness(tester);
  });
}
