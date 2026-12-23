// The protection bodies and the saved-record controllers (2026-12-24 review,
// DASH-05).
//
// `watchAlertThresholds` used to `watch` the whole `DeviceController` and the
// whole `DeviceFactsController`. Both notify on things a threshold never reads:
// a last-seen refresh (once a minute per live link), a rename, any OTHER unit
// being saved or cached. The three protection bodies have no other dependency
// on either, so each such notification rebuilt them.
//
// What the resolution reads from them is one value each — the unit's persisted
// class — so that is what is selected now. The risk the other way is worse
// than the waste (a control that silently keeps a stale threshold), so each
// test file half proves an input:
//
//   S1 — unrelated notifications of both controllers rebuild none of the three
//        bodies, on the primary path and inside a secondary-link scope.
//   S2 — each real input still moves the advisory line: the saved class, the
//        cached class, and the live device-type byte.
//
// CLEAN-ROOM: assertions derive from this project's own source and the review.
import 'dart:async';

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
import 'package:open_smart_batt/ui/dashboard/device_live_scope.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Database waits use a barrier, not a clock (support/db_settle.dart;
// root repo docs/knowledges/flutter-test-db-timing.md).
import 'support/db_settle.dart';

const String _unitA = 'AA:BB:CC:DD:EE:01';
const String _unitB = 'AA:BB:CC:DD:EE:02';

/// Inert BleService with a telemetry tap (as `alert_settings_p2_test.dart`).
class _FakeBleService extends BleService {
  final _telemetryOut = StreamController<TelemetrySample>.broadcast();

  @override
  Stream<TelemetrySample> get telemetry => _telemetryOut.stream;

  void emit(TelemetrySample s) => _telemetryOut.add(s);

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();

  @override
  Stream<bool> get scanning => const Stream<bool>.empty();

  @override
  bool get isScanning => false;

  @override
  Future<void> dispose() async {
    await _telemetryOut.close();
    await super.dispose();
  }
}

/// 11.2 V: a breach against the capacitor table's UV (11.5 V), and nothing a
/// unit with no class is judged against.
TelemetrySample _sample({int? deviceType}) => TelemetrySample(
      timestamp: DateTime.utc(2026, 12, 24, 10),
      deviceType: deviceType,
      pvlt: 11.2,
      temperatureC: 30,
      mode: 0,
    );

/// A secondary link's values for [_unitA] — only what the bodies read.
class _SecondarySource extends ChangeNotifier implements DeviceLiveSource {
  @override
  final TelemetrySample sample = _sample();

  @override
  String get deviceId => _unitA;
  @override
  bool get isOnline => true;
  @override
  bool get handingOff => false;
  @override
  ProductClass get packLabel => ProductClass.supercapacitor;
  @override
  DeviceCapabilities get capabilities =>
      capabilitiesForClass(ProductClass.supercapacitor);
  @override
  int? get mode => sample.mode;
  @override
  double? get pvlt => sample.pvlt;
  @override
  double? get svlt => sample.svlt;
  @override
  int? get temperatureC => sample.temperatureC;
  @override
  int? get twfRaw => sample.twfRaw;
  @override
  String? get dealerCode => sample.dealerCode;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final _bodies = <String, Widget Function(String id)>{
  'CapacitorControls': (id) => CapacitorControls(deviceId: id),
  'BatteryControls': (id) => BatteryControls(deviceId: id),
  'PackControls': (id) => PackControls(deviceId: id),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late AppServices services;
  late _FakeBleService ble;

  Future<void> boot(WidgetTester tester, List<SavedDevice> seed) async {
    await tester.runAsync(() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      ble = _FakeBleService();
      services = await AppServices.create(appDatabase: db, ble: ble);
      trackedServices = services;
      for (final d in seed) {
        await services.devices.save(d);
      }
    });
  }

  Future<void> drain(WidgetTester tester) async {
    await settleTracked(tester);
    await tester.pump();
  }

  /// Runs [op] (a controller call that writes the database) to completion.
  Future<void> run(WidgetTester tester, Future<void> Function() op) async {
    await tester.runAsync(op);
    await drain(tester);
  }

  Future<void> pump(WidgetTester tester, Widget body,
      {DeviceLiveSource? source}) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppServices>.value(value: services),
          Provider<BleService>.value(value: services.ble),
          Provider<DeviceRepo>.value(value: services.deviceRepo),
          ChangeNotifierProvider<SettingsController>.value(
              value: services.settings),
          ChangeNotifierProvider<DeviceController>.value(
              value: services.devices),
          ChangeNotifierProvider<DeviceFactsController>.value(
              value: services.facts),
          ChangeNotifierProvider<ConnectionController>.value(
              value: services.connection),
          ChangeNotifierProvider<TelemetryController>.value(
              value: services.telemetry),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: SingleChildScrollView(
              child: DeviceLiveScope(source: source, child: body),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> feed(WidgetTester tester, TelemetrySample s) async {
    await tester.runAsync(() async => ble.emit(s));
    await drain(tester);
  }

  final breachLine = find.textContaining('outside the warning range');

  /// Builds of a widget of [type] since the last reset.
  var builds = 0;
  void countBuildsOf(Type type) {
    builds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget.runtimeType == type) builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
  }

  /// Notifications of both controllers that change nothing a threshold reads:
  /// a rename and a last-seen refresh of this unit, another unit saved, and
  /// another unit's facts cached.
  Future<void> unrelatedNotifications(WidgetTester tester) async {
    var devicesNotified = 0, factsNotified = 0;
    void onDevices() => devicesNotified++;
    void onFacts() => factsNotified++;
    services.devices.addListener(onDevices);
    services.facts.addListener(onFacts);
    await run(tester, () => services.devices.rename(_unitA, 'A renamed'));
    await run(tester,
        () => services.devices.touch(_unitA, lastSeen: DateTime.now()));
    await run(tester, () => services.devices.save(const SavedDevice(
        id: _unitB, alias: 'B', productClass: ProductClass.smartBattery)));
    await run(tester, () => services.facts
        .record(_unitB, productClass: ProductClass.smartBattery));
    await run(tester, services.facts.load);
    services.devices.removeListener(onDevices);
    services.facts.removeListener(onFacts);
    // The control: the controllers did notify, so a zero below means the
    // bodies did not listen, not that nothing happened.
    expect(devicesNotified, greaterThanOrEqualTo(3));
    expect(factsNotified, greaterThanOrEqualTo(2));
  }

  tearDown(() async => services.dispose());

  for (final MapEntry(key: name, value: body) in _bodies.entries) {
    group(name, () {
      testWidgets('S1 — unrelated record notifications rebuild nothing',
          (tester) async {
        await boot(tester, const [
          SavedDevice(
              id: _unitA,
              alias: 'A',
              productClass: ProductClass.supercapacitor),
        ]);
        final widget = body(_unitA);
        await pump(tester, widget);
        await feed(tester, _sample());
        expect(breachLine, findsOneWidget,
            reason: 'the saved class resolves the capacitor table');

        countBuildsOf(widget.runtimeType);
        await unrelatedNotifications(tester);
        expect(builds, 0);
        expect(breachLine, findsOneWidget);
      });

      testWidgets('S1 — the same inside a secondary-link scope',
          (tester) async {
        await boot(tester, const [
          SavedDevice(
              id: _unitA,
              alias: 'A',
              productClass: ProductClass.supercapacitor),
        ]);
        final source = _SecondarySource();
        addTearDown(source.dispose);
        final widget = body(_unitA);
        await pump(tester, widget, source: source);
        expect(breachLine, findsOneWidget,
            reason: "judged from the scope's own reading");

        countBuildsOf(widget.runtimeType);
        await unrelatedNotifications(tester);
        expect(builds, 0);

        // The scope's own notification still rebuilds the body.
        source.notifyListeners();
        await tester.pump();
        expect(builds, 1);
      });

      testWidgets('S2 — the saved class still moves the line',
          (tester) async {
        await boot(tester, const [SavedDevice(id: _unitA, alias: 'A')]);
        await pump(tester, body(_unitA));
        await feed(tester, _sample());
        expect(breachLine, findsNothing,
            reason: 'no class yet: nothing to judge 11.2 V against');

        await run(tester, () => services.devices
            .setProductClass(_unitA, ProductClass.supercapacitor));
        expect(breachLine, findsOneWidget);
      });

      testWidgets('S2 — the cached class still moves the line',
          (tester) async {
        await boot(tester, const [SavedDevice(id: _unitA, alias: 'A')]);
        await pump(tester, body(_unitA));
        await feed(tester, _sample());
        expect(breachLine, findsNothing);

        await run(tester, () => services.facts
            .record(_unitA, productClass: ProductClass.supercapacitor));
        expect(breachLine, findsOneWidget);
      });

      testWidgets('S2 — the live device-type byte still moves the line',
          (tester) async {
        await boot(tester, const [
          SavedDevice(
              id: _unitA,
              alias: 'A',
              productClass: ProductClass.supercapacitor),
        ]);
        await pump(tester, body(_unitA));
        await feed(tester, _sample());
        expect(breachLine, findsOneWidget);

        // An unrecognised byte overrules the record (design 0080 §7.5.7).
        await feed(tester, _sample(deviceType: 0x31));
        expect(breachLine, findsNothing);
      });
    });
  }
}
