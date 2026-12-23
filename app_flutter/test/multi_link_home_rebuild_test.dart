// The home grid with two secondary links, and who rebuilds on whose sample
// (2026-12-24 review, HOME-04).
//
// `MultiLinkController` notifies on every sample of every secondary link. Each
// home tile used to `watch` the whole controller, so N live links rebuilt
// every card — the other unit's, the offline ones, the phone modules — N
// times a second. A card now selects the facts it draws for its own unit.
//
//   M1 / M2 — samples on one link rebuild that unit's tiles only.
//   M3      — the unit's own link going down and coming back still reaches
//             its card.
//   M4      — the card's other inputs (its name, the temperature unit) still
//             reach it.
//
// Builds are counted with the framework's rebuild hook and attributed to a
// unit through the [HomeTileView] each rebuilt tile sits in.
//
// CLEAN-ROOM: assertions derive from this project's own source and the review.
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
import 'package:open_smart_batt/ui/home/home_page.dart';
import 'package:open_smart_batt/ui/home/home_tiles.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Same two fakes as `multi_link_home_tiles_test.dart`, plus link-state and
// temperature control on the secondary.
class _FakePrimary extends BleService {
  @override
  Stream<List<DiscoveredDevice>> get scanResults =>
      Stream<List<DiscoveredDevice>>.value(const [
        DiscoveredDevice(id: 'A', name: 'A', rssi: -60),
        DiscoveredDevice(id: 'B', name: 'B', rssi: -60),
      ]);
  @override
  String? get connectedDeviceId => null;
  @override
  Stream<BleLinkState> get linkState => const Stream<BleLinkState>.empty();
  @override
  Stream<TelemetrySample> get telemetry => const Stream<TelemetrySample>.empty();
  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  bool get isScanning => false;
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
  Future<void> disconnect() async => _linkOut.add(BleLinkState.disconnected);

  /// The link drops / comes back by itself (not a release).
  void drop() => _linkOut.add(BleLinkState.disconnected);
  void up() => _linkOut.add(BleLinkState.ready);

  void sample(double pvlt) => _teleOut.add(TelemetrySample(
        timestamp: DateTime.now(),
        pvlt: pvlt,
        temperatureC: 25,
        deviceId: id,
      ));

  @override
  Future<void> dispose() async {
    await _linkOut.close();
    await _teleOut.close();
    await super.dispose();
  }
}

/// Real-time wait (inside `runAsync`) until [ok] holds; fails after 15 s.
Future<void> _until(bool Function() ok) async {
  final sw = Stopwatch()..start();
  while (!ok()) {
    if (sw.elapsed > const Duration(seconds: 15)) fail('_until: timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// The home widgets that read a link.
const _tileTypes = {'_DeviceTile', '_LiveReading', '_ModuleTile'};

/// Plain [Text] or a readout's [Text.rich].
Finder shows(String text) => find.textContaining(text, findRichText: true);

final _layout = HomeLayout([
  const HomeTile.device('A'),
  const HomeTile.module(DisplayModule.readouts, deviceId: 'A'),
  const HomeTile.device('B'),
  const HomeTile.module(DisplayModule.readouts, deviceId: 'B'),
  const HomeTile.module(DisplayModule.clock),
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  /// Tile builds since the last reset, by unit ('phone' for a module that
  /// reads no unit).
  final builds = <String, int>{};
  int buildsOf(String unit) => builds[unit] ?? 0;
  void installCounter() {
    debugOnRebuildDirtyWidget = (element, _) {
      if (!_tileTypes.contains(element.widget.runtimeType.toString())) return;
      final tile = element.findAncestorWidgetOfExactType<HomeTileView>()?.tile;
      final unit = tile?.deviceId ?? 'phone';
      builds[unit] = buildsOf(unit) + 1;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
  }

  late AppServices s;
  late List<_FakeSecondary> secs;
  _FakeSecondary link(String id) => secs.firstWhere((b) => b.id == id);

  Future<void> pumpGrid(WidgetTester tester) async {
    final markers = Directory.systemTemp.createTempSync('osb_ml_rebuild');
    AckMarker.debugDirectoryOverride = markers;
    secs = <_FakeSecondary>[];
    await tester.runAsync(() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      s = await AppServices.create(
        appDatabase: db,
        ble: _FakePrimary(),
        multiLinkBuild: true,
        multiLinkBleFactory: () => _FakeSecondary(secs),
      );
      for (final d in [
        const SavedDevice(
            id: 'A', alias: 'Bat A', productClass: ProductClass.smartBattery),
        const SavedDevice(
            id: 'B', alias: 'Bat B', productClass: ProductClass.smartBattery),
      ]) {
        await s.devices.save(d);
      }
      await s.settings.setHomeLayout(_layout.encode());
      await s.multiLink!.setEnabled(true);
      await _until(() => {for (final b in secs) b.id}.containsAll(['A', 'B']));
      link('A').sample(13.25);
      link('B').sample(12.20);
      // Each link's first sample also writes `lastSeen`; wait for that write
      // and its reload here, so none lands during the counted frames (the
      // next one is a minute away).
      await _until(() =>
          s.multiLink!.telemetryFor('A')?.sample.pvlt == 13.25 &&
          s.multiLink!.telemetryFor('B')?.sample.pvlt == 12.20 &&
          s.devices.deviceFor('A')?.lastValue == 13.25 &&
          s.devices.deviceFor('B')?.lastValue == 12.20);
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await s.pending.drain();
        await s.dispose();
      });
      AckMarker.debugDirectoryOverride = null;
      markers.deleteSync(recursive: true);
    });

    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<BleService>.value(value: s.ble),
          ChangeNotifierProvider<SettingsController>.value(value: s.settings),
          ChangeNotifierProvider<DeviceController>.value(value: s.devices),
          ChangeNotifierProvider<ConnectionController>.value(
              value: s.connection),
          ChangeNotifierProvider<TelemetryController>.value(value: s.telemetry),
          ChangeNotifierProvider<GForceController>.value(value: s.gforce),
          ChangeNotifierProvider<GpsSpeedController>.value(value: s.speed),
          ChangeNotifierProvider<MultiLinkController>.value(
              value: s.multiLink!),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const Scaffold(body: HomePage()),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('LIVE'), findsNWidgets(2),
        reason: 'precondition: both units live on their own links');
    expect(shows('13.25'), findsNWidgets(2));
    expect(shows('12.20'), findsNWidgets(2));
  }

  /// A link event reaches the controller during one pump and the widgets on
  /// the next, so every event gets two.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  Future<void> samples(WidgetTester tester, String id, List<double> v) async {
    for (final x in v) {
      link(id).sample(x);
      await settle(tester);
    }
  }

  testWidgets("M1: samples on B rebuild B's tiles and nobody else's",
      (tester) async {
    await pumpGrid(tester);
    installCounter();
    builds.clear();
    await samples(tester, 'B', [12.21, 12.22, 12.23]);
    expect(buildsOf('B'), greaterThanOrEqualTo(3),
        reason: "control: B's own samples rebuild B's tiles");
    expect(shows('12.23'), findsNWidgets(2),
        reason: "B's device card and B's readouts");
    expect(buildsOf('A'), 0, reason: "A's tiles draw nothing of B's link");
    expect(buildsOf('phone'), 0,
        reason: 'a phone module draws nothing of any link');
  });

  testWidgets("M2: samples on A rebuild A's tiles and nobody else's",
      (tester) async {
    await pumpGrid(tester);
    installCounter();
    builds.clear();
    await samples(tester, 'A', [13.26, 13.27, 13.28]);
    expect(buildsOf('A'), greaterThanOrEqualTo(3));
    expect(shows('13.28'), findsNWidgets(2),
        reason: "A's device card and readouts follow A's own samples");
    expect(buildsOf('B'), 0, reason: "B's tiles draw nothing of A's link");
    expect(buildsOf('phone'), 0);
  });

  testWidgets("M3: A's link going down and back up reaches A's card",
      (tester) async {
    await pumpGrid(tester);
    installCounter();
    builds.clear();
    link('A').drop();
    await settle(tester);
    expect(s.multiLink!.isOnlineFor('A'), isFalse);
    expect(buildsOf('A'), greaterThan(0));
    expect(find.text('LIVE'), findsOneWidget,
        reason: "A's device card is offline at once");
    expect(find.byType(HomeWaitingTile), findsOneWidget,
        reason: "A's readouts went to the waiting tile");

    builds.clear();
    link('A').up();
    await settle(tester);
    expect(s.multiLink!.isOnlineFor('A'), isTrue);
    expect(buildsOf('A'), greaterThan(0));
    expect(find.text('LIVE'), findsNWidgets(2),
        reason: "A's device card is live again at once");
    expect(find.byType(HomeWaitingTile), findsNothing);
    await samples(tester, 'A', [13.31]);
    expect(shows('13.31'), findsNWidgets(2));
  });

  testWidgets("M4: A's name and the temperature unit still reach A's card",
      (tester) async {
    await pumpGrid(tester);
    expect(shows('°C'), findsNWidgets(2));
    await tester.runAsync(() async {
      await s.devices.rename('A', 'Bat A2');
      await s.settings.setTempUnit(TempUnit.fahrenheit);
    });
    await settle(tester);
    expect(find.text('Bat A2'), findsWidgets);
    expect(shows('°F'), findsNWidgets(2));
    expect(shows('°C'), findsNothing);
  });
}
