// Review Q3 (DEVHIST-02) — the History tab's CSV export offers the unit chosen
// in the tab's own device menu.
//
// THE DEFECT. The History tab called `chooseExportScope` without saying which
// unit it was showing, so the sheet's "this device" row was the unit on the
// LINK. Menu on B while the phone held A ⇒ the sheet offered A and "all
// devices", and nothing named B — the unit every number on the screen belonged
// to. Offline it was worse: no unit on the link, so the sheet offered only
// "all devices".
//
// THE RULING. Owner ruling 2026-12-24 (review Q3): add "the unit chosen on
// screen", and keep "all devices". The second half is not decoration: design
// 0043 §3.5.1 keeps the all-devices export on this tab because it is the only
// way to get the rows that belong to no unit. So the tab passes a PREFERRED
// unit, never the detail page's pinning `deviceId` — that one would take the
// all-devices row away (T65-9 in `device_history_export_test.dart`).
//
// What is pinned here:
//   Q3-1  menu on B, A on the link → "this device" is B, "all devices" stays,
//         and the exported FILE holds only B's rows (driven end to end through
//         the real screen and a stubbed share sheet).
//   Q3-2  same premise, at the `chooseExportScope` level: B's identity, and
//         none of the link's serial or class leaks onto it (`isLive` asked).
//   Q3-3  nothing connected, B preferred → B is still offered, with "all
//         devices" beside it.
//   Q3-4  no preferred unit → unchanged (the connected unit, plus all devices).
//
// ⚠️ MECHANICS: real file I/O only inside `tester.runAsync`, database waits on
// the barrier (support/db_settle.dart) — see `export_brand_header_test.dart`
// for why both are required.
//
// CLEAN-ROOM: expectations derive from this project's own source.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/history/history_screen.dart';
import 'package:open_smart_batt/ui/util/export_scope.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/db_settle.dart';

/// BleService stub: nothing here reaches the plugin channel.
class _StubBle extends BleService {
  final _telemetryOut = StreamController<TelemetrySample>.broadcast();
  final _linkOut = StreamController<BleLinkState>.broadcast();

  String? connected;

  @override
  String? get connectedDeviceId => connected;
  @override
  Stream<TelemetrySample> get telemetry => _telemetryOut.stream;
  @override
  Stream<BleLinkState> get linkState => _linkOut.stream;
  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  bool get isScanning => false;

  void emitTelemetry(TelemetrySample s) => _telemetryOut.add(s);
  void emitLink(BleLinkState s) => _linkOut.add(s);

  @override
  Future<void> dispose() async {
    await _telemetryOut.close();
    await _linkOut.close();
    await super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  // A is the unit on the link, B the unit the menu is on. Distinct serials and
  // classes, because those are what reach the FILENAME.
  const unitA = 'DEV-A';
  const unitB = 'DEV-B';
  const nameA = 'Rear battery';
  const nameB = 'Front capacitor';

  late Directory tmp;
  late AppServices services;
  late _StubBle ble;
  final shared = <String>[];

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('osb-history-export-scope');
    shared.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // `exportTempFile` asks path_provider where to write; share_plus reads
    // back any non-empty string other than its own `…/unavailable` as success.
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => call.method == 'getTemporaryDirectory' ? tmp.path : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/share'),
      (call) async {
        final args = call.arguments;
        if (args is Map) {
          for (final p in (args['paths'] as List?) ?? const []) {
            shared.add(p as String);
          }
        }
        return 'com.example.test';
      },
    );
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/share'), null);
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  /// Both units saved with serials and classes, and each with history rows the
  /// other does not have — plus one row that belongs to no unit, the reason
  /// "all devices" has to stay on this tab.
  Future<void> boot(WidgetTester tester) async {
    await tester.runAsync(() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      ble = _StubBle();
      services = await AppServices.create(appDatabase: db, ble: ble);
      trackedServices = services;
      await services.devices.saveNew(unitA, nameA,
          productClass: ProductClass.smartBattery);
      await services.devices.saveNew(unitB, nameB,
          productClass: ProductClass.supercapacitor);
      await services.devices.setIdentity(unitA, serial: 'AAAA1111');
      await services.devices.setIdentity(unitB, serial: 'BBBB2222');
      final now = DateTime.now();
      for (var m = 10; m > 5; m--) {
        await services.historyRepo.insertSample(
          TelemetrySample(
              timestamp: now.subtract(Duration(minutes: m)), pvlt: 12.8),
          deviceId: unitA,
        );
        await services.historyRepo.insertSample(
          TelemetrySample(
              timestamp: now.subtract(Duration(minutes: m, seconds: 30)),
              pvlt: 13.9),
          deviceId: unitB,
        );
      }
      await services.historyRepo.insertSample(
        TelemetrySample(
            timestamp: now.subtract(const Duration(minutes: 4)), pvlt: 13.0),
      );
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(services.dispose);
    });
  }

  Future<void> connectTo(WidgetTester tester, String id) async {
    ble.connected = id;
    await tester.runAsync(() async => ble.emitLink(BleLinkState.ready));
    await settleDb(tester, services);
  }

  Future<void> settleAll(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await settleDb(tester, services);
    await tester.pumpAndSettle();
  }

  Widget host(Widget home) => MultiProvider(
        providers: [
          Provider<AppServices>.value(value: services),
          Provider<BleService>.value(value: services.ble),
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
          ChangeNotifierProvider<GForceController>.value(
              value: services.gforce),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: home,
        ),
      );

  /// Opens the sheet through [chooseExportScope] exactly as the History tab
  /// calls it, and returns whatever the tapped row resolved to.
  Future<ExportTarget?> openSheet(
    WidgetTester tester, {
    required String? preferredDeviceId,
    Future<void> Function(AppLocalizations l10n)? inspect,
    bool tapAllDevices = false,
  }) async {
    ExportTarget? result;
    await tester.pumpWidget(host(Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () async {
              result = await chooseExportScope(
                context,
                offerSession: false,
                offerGranularity: true,
                preferredDeviceId: preferredDeviceId,
              );
            },
            child: const Text('export'),
          ),
        ),
      ),
    )));
    await tester.tap(find.text('export'));
    await settleAll(tester);
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    if (inspect != null) await inspect(l10n);
    await tester.tap(tapAllDevices
        ? find.text(l10n.exportScopeAllDevices)
        : find.textContaining(RegExp(r'^This device')));
    await settleAll(tester);
    return result;
  }

  testWidgets(
      '🔴 Q3-1 — menu on B with A on the link: the sheet offers B and all '
      'devices, and the file holds only B', (tester) async {
    await boot(tester);
    await connectTo(tester, unitA);
    expect(services.telemetry.recordingDeviceId, unitA,
        reason: 'the premise: the LINK holds the other unit');
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    await tester.pumpWidget(host(const Scaffold(body: HistoryScreen())));
    await settleTracked(tester);
    await pumpUntilNoSpinner(tester,
        waitingFor: 'the History screen to finish loading');
    await tester.pump();
    // Opens on the connected unit (design 0043 §3.3) — switch the menu to B.
    await tester.tap(find.byType(MenuAnchor));
    await tester.pumpAndSettle();
    await tester.tap(find.text(nameB).last);
    await settleTracked(tester);
    await pumpUntilNoSpinner(tester,
        waitingFor: 'the History screen to reload for B');
    await tester.pump();

    await tester.tap(find.text(l10n.historyExportCsv));
    await settleAll(tester);

    final thisDevice = find.textContaining(RegExp(r'^This device'));
    expect(thisDevice, findsOneWidget);
    final label = tester.widget<Text>(thisDevice).data!;
    expect(label, contains(nameB), reason: 'the unit the menu is on');
    expect(label, isNot(contains(nameA)),
        reason: 'not the unit that happens to be on the link');
    expect(find.text(l10n.exportScopeAllDevices), findsOneWidget,
        reason: 'design 0043 §3.5.1: the only way to the unattributed rows');

    await tester.tap(thisDevice);
    final clock = Stopwatch()..start();
    while (shared.isEmpty) {
      if (clock.elapsed > const Duration(seconds: 20)) {
        fail('nothing shared after 20 s');
      }
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() async {
        await servicesBarrier(services);
        await Future<void>.delayed(const Duration(milliseconds: 5));
      });
    }
    await tester.pump();

    late List<String> lines;
    await tester.runAsync(() async {
      lines = await File(shared.last).readAsLines();
    });
    expect(shared.last, contains('BBBB2222'),
        reason: "the filename names B, by B's serial");
    final data = [
      for (final l in lines.skip(1))
        if (!l.startsWith('#') && !l.startsWith('\uFEFF') && l.contains(','))
          l,
    ];
    // Each data row carries its unit's label in the `device` column.
    final rows = data.where((l) => l.contains(nameB)).toList();
    expect(rows, hasLength(5), reason: "every one of B's rows");
    expect(data.where((l) => l.contains(nameA)), isEmpty,
        reason: "none of A's rows");
    expect(data.where((l) => l.contains('12.8')), isEmpty,
        reason: "A's voltage appears nowhere in the rows");
  });

  testWidgets(
      'Q3-2 — a preferred unit that is NOT on the link borrows nothing from it',
      (tester) async {
    await boot(tester);
    await connectTo(tester, unitA);

    final target = await openSheet(tester, preferredDeviceId: unitB);

    expect(target!.scope, ExportScope.currentDevice);
    expect(target.deviceId, unitB);
    expect(target.ident, 'BBBB2222');
    expect(target.classSlug, 'capacitor');
    expect(target.ident, isNot(contains('AAAA')));
  });

  testWidgets(
      '🔴 Q3-3 — nothing connected: B is still offered, beside all devices',
      (tester) async {
    // The old offline path skipped the device row entirely — there was no
    // unit on the link to name — so a dealer looking at B's history could
    // only export the whole phone.
    await boot(tester);
    expect(services.telemetry.recordingDeviceId, isNull,
        reason: 'the premise: nothing is connected');

    final target = await openSheet(
      tester,
      preferredDeviceId: unitB,
      inspect: (l10n) async {
        expect(find.textContaining(nameB), findsOneWidget);
        expect(find.text(l10n.exportScopeAllDevices), findsOneWidget);
      },
    );

    expect(target!.scope, ExportScope.currentDevice);
    expect(target.deviceId, unitB);
    expect(target.ident, 'BBBB2222');
  });

  testWidgets('Q3-3b — and "all devices" from that sheet is still everything',
      (tester) async {
    await boot(tester);
    final target = await openSheet(tester,
        preferredDeviceId: unitB, tapAllDevices: true);
    expect(target!.scope, ExportScope.allDevices);
    expect(target.deviceId, isNull,
        reason: 'unscoped, so the rows with no unit are in it');
  });

  testWidgets('Q3-4 — no preferred unit: the connected unit, as before',
      (tester) async {
    // The control: with nothing named, the sheet is exactly what it was —
    // the unit on the link, plus all devices.
    await boot(tester);
    await connectTo(tester, unitA);

    final target = await openSheet(
      tester,
      preferredDeviceId: null,
      inspect: (l10n) async {
        expect(find.textContaining(nameA), findsOneWidget);
        expect(find.text(l10n.exportScopeAllDevices), findsOneWidget);
      },
    );

    expect(target!.deviceId, unitA);
    expect(target.ident, 'AAAA1111');
  });
}
