// The warning settings page's 「目前讀數」 column belongs to the page's unit
// (2026-12-24 review).
//
// It used to be the PRIMARY link's sample whatever unit the page was opened
// for, so with two units connected the page for B printed A's voltage beside
// B's limits — and a page for an offline unit printed whichever unit happened
// to be on the primary. The thresholds on the same page were already guarded
// against exactly this (design 0079 §0.3); the reading was not.
//
// What is pinned here:
//   R1 B on a secondary, A on the primary ⇒ B's page reads B's link
//   R2 B on no link, A on the primary ⇒ B's page reads nothing, and none of A
//   R3 B on no link, A on a secondary only ⇒ the same
//   R4 the single-link case: A's page with A on the primary reads A
//
// CLEAN-ROOM: expectations derive from this project's own source.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/alerts/alert_settings_page.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Database waits use a barrier, not a clock (support/db_settle.dart;
// root repo docs/knowledges/flutter-test-db-timing.md).
import 'support/db_settle.dart';

/// The primary link, driven by hand: [up] opens a session for a unit the way
/// the real transport's `ready` does, [emit] puts a frame on it.
class _FakePrimary extends BleService {
  final _linkOut = StreamController<BleLinkState>.broadcast();
  final _teleOut = StreamController<TelemetrySample>.broadcast();
  String? connectedId;

  /// What a presence scan reports.
  List<String> nearby = const <String>[];

  @override
  String? get connectedDeviceId => connectedId;
  @override
  Stream<BleLinkState> get linkState => _linkOut.stream;
  @override
  Stream<TelemetrySample> get telemetry => _teleOut.stream;
  @override
  Stream<BluetoothAdapterState> get adapterState =>
      Stream<BluetoothAdapterState>.value(BluetoothAdapterState.on);
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  bool get isScanning => false;
  @override
  Stream<List<DiscoveredDevice>> get scanResults =>
      Stream<List<DiscoveredDevice>>.value([
        for (final id in nearby) DiscoveredDevice(id: id, name: id, rssi: -60),
      ]);

  @override
  Future<void> connect(String deviceId,
      {Duration? timeout, bool autoConnect = false}) async {}

  @override
  Future<void> disconnect() async {}

  void up(String id) {
    connectedId = id;
    _linkOut.add(BleLinkState.ready);
  }

  void emit(TelemetrySample s) => _teleOut.add(s);

  @override
  Future<void> dispose() async {
    await _linkOut.close();
    await _teleOut.close();
    await super.dispose();
  }
}

class _FakeSecondary extends BleService {
  _FakeSecondary(this.all) {
    all.add(this);
  }
  final List<_FakeSecondary> all;
  final _linkOut = StreamController<BleLinkState>.broadcast();
  final _teleOut = StreamController<TelemetrySample>.broadcast();
  String? id;

  @override
  Stream<BleLinkState> get linkState => _linkOut.stream;
  @override
  Stream<TelemetrySample> get telemetry => _teleOut.stream;
  @override
  Stream<BlePacketEvent> get packets => const Stream<BlePacketEvent>.empty();
  @override
  Stream<String> get diagnostics => const Stream<String>.empty();

  @override
  Future<void> connect(String deviceId,
      {Duration? timeout, bool autoConnect = false}) async {
    id = deviceId;
    _linkOut.add(BleLinkState.ready);
  }

  @override
  Future<void> disconnect() async {
    _linkOut.add(BleLinkState.disconnected);
  }

  void sample(TelemetrySample s) => _teleOut.add(s.copyWith(deviceId: id));

  @override
  Future<void> dispose() async {
    await _linkOut.close();
    await _teleOut.close();
    await super.dispose();
  }
}

/// A `0x02` battery frame. Readings are chosen to collide with none of the
/// page's limits (15.00 V / 11.50 V / 80 °C), so a `find.text` on one can only
/// match the reading column.
TelemetrySample _battery(double pvlt, int temperatureC) => TelemetrySample(
      timestamp: DateTime(2026, 12, 24, 12),
      deviceType: 0x02,
      pvlt: pvlt,
      temperatureC: temperatureC,
      mode: 0,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Directory markers;
  late _FakePrimary primary;
  late List<_FakeSecondary> secs;
  late AppServices s;
  late DateTime now;

  _FakeSecondary sec(String id) => secs.lastWhere((b) => b.id == id);

  setUp(() {
    markers = Directory.systemTemp.createTempSync('osb_set02');
    AckMarker.debugDirectoryOverride = markers;
    secs = <_FakeSecondary>[];
    now = DateTime(2026, 12, 24, 12);
  });

  tearDown(() {
    AckMarker.debugDirectoryOverride = null;
    markers.deleteSync(recursive: true);
  });

  /// Saved batteries A and B. [primaryId] goes up on the primary link and
  /// sends 13.31 V / 34 °C; every id in [secondaryIds] is in range and gets a
  /// secondary link (multi-link on), and B's sends 12.20 V / 27 °C, A's
  /// 13.62 V / 36 °C.
  Future<void> bootServices(
      {String? primaryId, Set<String> secondaryIds = const {}}) async {
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    primary = _FakePrimary()..nearby = secondaryIds.toList();
    s = await AppServices.create(
      appDatabase: db,
      ble: primary,
      multiLinkBuild: true,
      multiLinkBleFactory: () => _FakeSecondary(secs),
      multiLinkClock: () => now,
    );
    trackedServices = s;
    for (final id in const ['A', 'B']) {
      await s.devices.save(SavedDevice(
          id: id, alias: 'Battery $id', productClass: ProductClass.smartBattery));
    }
    if (primaryId != null) {
      primary.up(primaryId);
      await settleServices(s);
      primary.emit(_battery(13.31, 34).copyWith(deviceId: primaryId));
      await settleServices(s);
    }
    if (secondaryIds.isNotEmpty) {
      await s.multiLink!.setEnabled(true);
      await settleServices(s);
      for (final id in secondaryIds) {
        sec(id).sample(id == 'B' ? _battery(12.20, 27) : _battery(13.62, 36));
      }
      await settleServices(s);
    }
  }

  Future<void> pumpPage(WidgetTester tester, String id) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppServices>.value(value: s),
          Provider<BleService>.value(value: s.ble),
          Provider<DeviceRepo>.value(value: s.deviceRepo),
          ChangeNotifierProvider<SettingsController>.value(value: s.settings),
          ChangeNotifierProvider<DeviceController>.value(value: s.devices),
          ChangeNotifierProvider<DeviceFactsController>.value(value: s.facts),
          ChangeNotifierProvider<ConnectionController>.value(
              value: s.connection),
          ChangeNotifierProvider<TelemetryController>.value(value: s.telemetry),
          ChangeNotifierProvider<AlertController>.value(value: s.alerts),
          ChangeNotifierProvider<MultiLinkController>.value(
              value: s.multiLink!),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: AlertSettingsPage(deviceId: id),
        ),
      ),
    );
    await tester.pump();
    await settleTracked(tester);
    await tester.pump();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await s.pending.drain();
      await s.dispose();
    });
  }

  testWidgets('R1: B on a secondary, A on the primary ⇒ B\'s page reads B',
      (tester) async {
    await tester.runAsync(
        () => bootServices(primaryId: 'A', secondaryIds: const {'B'}));
    expect(s.telemetry.recordingDeviceId, 'A', reason: 'precondition');
    expect(s.multiLink!.isOnlineFor('B'), isTrue, reason: 'precondition');
    await pumpPage(tester, 'B');

    expect(find.text('12.20 V'), findsNWidgets(2),
        reason: 'B\'s own voltage, on both voltage rows');
    expect(find.text('27 °C'), findsOneWidget);
    expect(find.text('13.31 V'), findsNothing, reason: 'never A\'s reading');
    expect(find.text('34 °C'), findsNothing);
    await unmount(tester);
  });

  testWidgets('R2: B on no link, A on the primary ⇒ no reading, none of A\'s',
      (tester) async {
    await tester.runAsync(() => bootServices(primaryId: 'A'));
    expect(s.multiLink!.isOnlineFor('B'), isFalse, reason: 'precondition');
    await pumpPage(tester, 'B');

    expect(find.text('13.31 V'), findsNothing);
    expect(find.text('34 °C'), findsNothing);
    expect(find.text('--'), findsNWidgets(3),
        reason: 'the row\'s own "no reading", on all three rows');
    await unmount(tester);
  });

  testWidgets('R3: B on no link, A on a secondary only ⇒ none of A\'s either',
      (tester) async {
    await tester.runAsync(() => bootServices(secondaryIds: const {'A'}));
    expect(s.multiLink!.isOnlineFor('A'), isTrue, reason: 'precondition');
    await pumpPage(tester, 'B');

    expect(find.text('13.62 V'), findsNothing);
    expect(find.text('36 °C'), findsNothing);
    expect(find.text('--'), findsNWidgets(3));
    await unmount(tester);
  });

  testWidgets('R4: the single-link case is unchanged — A\'s page reads A',
      (tester) async {
    await tester.runAsync(() => bootServices(primaryId: 'A'));
    await pumpPage(tester, 'A');

    expect(find.text('13.31 V'), findsNWidgets(2));
    expect(find.text('34 °C'), findsOneWidget);
    expect(find.text('--'), findsNothing);
    await unmount(tester);
  });
}
