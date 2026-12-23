// The History tab and the telemetry rate (2026-12-24 review).
//
// `TelemetryController` notifies on EVERY decoded frame — several times a
// second on a live link. The History screen used to `watch` it for one field
// that changes on connect and disconnect, and it sat in the shell's
// IndexedStack, which builds and lays out its offstage children. So with a unit
// connected the screen rebuilt — chart, stats and an eagerly built list of up
// to `kHistoryRowCap` rows — at telemetry rate, on whichever tab the user was
// actually looking at.
//
// Two independent fixes, one test each:
//
//   R1 — on another tab the screen is not mounted, so a frame builds nothing
//        of it (`main.dart`, the History slot).
//   R2 — on its own tab, a frame that changes nothing it reads rebuilds
//        nothing (`select` instead of `watch`, here and in
//        `watchAlertThresholds`). The control half of R2 proves the counter
//        can see a rebuild at all: a frame that DOES change the session's unit
//        rebuilds the screen.
//
// Builds are counted with the framework's own rebuild hook
// ([debugOnRebuildDirtyWidget]), which fires for a dirty element's rebuild and
// for a parent-driven update alike — so a row rebuilt only because the screen
// above it rebuilt is counted too.
//
// CLEAN-ROOM: assertions derive from this project's own source and the review.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/main.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/ui/history/history_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Database waits use a barrier, not a clock (support/db_settle.dart;
// root repo docs/knowledges/flutter-test-db-timing.md).
import 'support/db_settle.dart';

/// Inert BleService with a telemetry tap: frames are pushed in by the test.
class _FakeBleService extends BleService {
  final _telemetryOut = StreamController<TelemetrySample>.broadcast();

  @override
  Stream<TelemetrySample> get telemetry => _telemetryOut.stream;

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();

  @override
  Stream<bool> get scanning => const Stream<bool>.empty();

  @override
  bool get isScanning => false;

  @override
  Future<bool> ensurePermissions() async => true;

  // The devices tab starts a scan when it becomes visible; the real one would
  // wait on a timer this fake-async zone never advances.
  @override
  Future<void> startScan(
      {Duration timeout = const Duration(seconds: 15)}) async {}

  @override
  Future<void> stopScan() async {}

  void emit(TelemetrySample s) => _telemetryOut.add(s);

  @override
  Future<void> dispose() async {
    await _telemetryOut.close();
    await super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  const unit = 'DEV-AA';

  late _FakeBleService ble;

  Future<void> drain(WidgetTester tester) async {
    await settleTracked(tester);
    await tester.pump();
  }

  /// Builds of the History screen and of its rows since the last [reset].
  var screenBuilds = 0;
  var rowBuilds = 0;
  void reset() {
    screenBuilds = 0;
    rowBuilds = 0;
  }

  void installCounter() {
    debugOnRebuildDirtyWidget = (element, _) {
      final w = element.widget;
      if (w is HistoryScreen) screenBuilds++;
      if (w is HistoryRow) rowBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
  }

  Future<AppServices> pumpShell(WidgetTester tester) async {
    late final AppServices services;
    await tester.runAsync(() async {
      final appDb = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      ble = _FakeBleService();
      services = await AppServices.create(appDatabase: appDb, ble: ble);
      trackedServices = services;
      // A dozen one-minute windows for one unit, so the list has rows to
      // (not) rebuild. Recent minutes, so the default "today" range shows them.
      final now = DateTime.now();
      for (var m = 1; m <= 12; m++) {
        await services.historyRepo.insertSample(
          TelemetrySample(
              timestamp: now.subtract(Duration(minutes: m)), pvlt: 13.5),
          deviceId: unit,
        );
      }
    });
    // Portrait phone shell (bottom bar), as `nav_shell_test.dart` pins it.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(OpenSmartBattApp(services: services));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await drain(tester);
    final ack = find.text('我了解，開始使用');
    if (ack.evaluate().isNotEmpty) {
      await tester.tap(ack);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(services.dispose);
    });
    return services;
  }

  Future<void> openHistory(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pump();
    await drain(tester);
    await pumpUntilNoSpinner(tester,
        waitingFor: 'the History screen to finish loading');
    await tester.pump();
  }

  /// Push [n] frames through the real telemetry path, one pump each, and
  /// return how many times the controller notified.
  Future<int> frames(WidgetTester tester, AppServices s, int n) async {
    var notified = 0;
    void count() => notified++;
    s.telemetry.addListener(count);
    for (var i = 0; i < n; i++) {
      ble.emit(TelemetrySample(timestamp: DateTime.now(), pvlt: 13.4));
      await tester.pump();
    }
    s.telemetry.removeListener(count);
    return notified;
  }

  testWidgets('R1: on another tab, telemetry frames build nothing of History',
      (tester) async {
    final s = await pumpShell(tester);
    s.connection.session.begin(unit);
    // Visit History first — the reported case is "was on History, moved on".
    await openHistory(tester);
    expect(find.byType(HistoryRow), findsWidgets,
        reason: 'precondition: the list has rows to rebuild');

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    await drain(tester);

    installCounter();
    reset();
    final notified = await frames(tester, s, 5);

    expect(notified, 5,
        reason: 'precondition: every frame reached the controller and '
            'notified — otherwise zero builds below would prove nothing');
    expect(screenBuilds, 0,
        reason: 'History is not the selected tab; it must not build at '
            'telemetry rate behind Settings');
    expect(rowBuilds, 0);
    expect(find.byType(HistoryScreen, skipOffstage: false), findsNothing,
        reason: 'not mounted at all while another tab is selected');
  });

  testWidgets(
      'R2: on its own tab, a frame that changes nothing it reads rebuilds '
      'nothing', (tester) async {
    final s = await pumpShell(tester);
    s.connection.session.begin(unit);
    await openHistory(tester);
    expect(find.byType(HistoryRow), findsWidgets,
        reason: 'precondition: the list has rows to rebuild');

    installCounter();
    reset();
    final notified = await frames(tester, s, 5);

    expect(notified, 5, reason: 'precondition: the controller notified');
    expect(screenBuilds, 0,
        reason: 'same session unit, same device-type byte — nothing the '
            'screen reads moved');
    expect(rowBuilds, 0, reason: 'and so not one row was rebuilt');

    // Control: the counter does see a rebuild when a selected field changes.
    // Ending the session changes `recordingDeviceId`; the next frame's notify
    // is what the selector compares on.
    s.connection.session.end();
    reset();
    await frames(tester, s, 1);
    expect(screenBuilds, greaterThan(0),
        reason: 'the session unit changed, so the screen must rebuild — '
            'without this the zeros above could be a blind counter');
  });
}
