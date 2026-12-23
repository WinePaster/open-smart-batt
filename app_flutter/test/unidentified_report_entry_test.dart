// 2026-12-24 review (FEAT-01): the two dead-end device pages offer the
// Settings 「回報問題」 flow, pinned to the page's unit.
//
//   * `UnidentifiedView` tells the user to send us a diagnostic record. Its
//     button was an optional callback that the only caller never passed, so
//     it never appeared.
//   * `ClassPendingView`, once it has timed out, now offers the same entry
//     under its reconnect button (and still nothing while it is only waiting).
//
// What has to hold, for a unit that is connected but NOT saved (the usual
// case on these pages):
//   E1  the button is there, with the Settings row's own wording;
//   E2  pressing it opens the report dialog, and the bundle it shares is
//       scoped to THIS unit — not to "all devices", not to another unit.
//
// MECHANICS as in `report_problem_test.dart`: the share sheet and the temp
// directory are mocked channels, and the zip that reaches the share is read
// back. Database waits use the barrier in support/db_settle.dart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'support/db_settle.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/config/app_config.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/dashboard/class_pending_view.dart';
import 'package:open_smart_batt/ui/dashboard/unidentified_view.dart';
import 'package:open_smart_batt/ui/util/report_bundle.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A unit that is on the link and was never saved. Shaped like an Android
/// address on purpose: it must reach the report only as the export ident.
const _unsavedId = 'AA:BB:CC:DD:EE:01';

/// Inert BleService — nothing here touches the link.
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
  Future<void> dispose() async {
    await _telemetryOut.close();
    await super.dispose();
  }
}

/// A connection whose class wait has run for [waited].
class _PendingConn extends ConnectionController {
  _PendingConn(super.ble, {required super.settings, required this.waited});

  final Duration waited;

  @override
  Duration? get pendingFor => waited;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Directory tmp;
  late AppServices services;
  late AppLocalizations l10n;
  final shared = <String>[];

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('osb-report-entry');
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    shared.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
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
    await services.dispose();
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<void> boot(WidgetTester tester) async {
    await tester.runAsync(() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      services =
          await AppServices.create(appDatabase: db, ble: _FakeBleService());
      trackedServices = services;
      // A second, SAVED unit, so "scoped to this unit" has something to be
      // told apart from.
      await services.devices.saveNew('DEV-SAVED', 'Cap #1');
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
    });
  }

  Future<void> settle(WidgetTester tester,
      {int rounds = 20, bool untilShared = false}) async {
    if (untilShared) {
      final clock = Stopwatch()..start();
      while (shared.isEmpty) {
        if (clock.elapsed > const Duration(seconds: 20)) {
          fail('settle(untilShared): nothing shared after 20 s');
        }
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(() async {
          await servicesBarrier(services);
          await Future<void>.delayed(const Duration(milliseconds: 5));
        });
      }
    } else {
      for (var i = 0; i < rounds; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(() => servicesBarrier(services));
      }
    }
    await tester.pump();
  }

  Future<void> pumpPage(WidgetTester tester, Widget page,
      {ConnectionController? conn}) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(AppConfigScope(
      config: AppConfig.open,
      child: MultiProvider(
        providers: [
          Provider<AppServices>.value(value: services),
          Provider<BleService>.value(value: services.ble),
          ChangeNotifierProvider<SettingsController>.value(
              value: services.settings),
          ChangeNotifierProvider<DeviceController>.value(
              value: services.devices),
          ChangeNotifierProvider<ConnectionController>.value(
              value: conn ?? services.connection),
          ChangeNotifierProvider<TelemetryController>.value(
              value: services.telemetry),
          ChangeNotifierProvider<AlertController>.value(
              value: services.alerts),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(body: page),
        ),
      ),
    ));
    await tester.pump();
    await settle(tester, rounds: 5);
  }

  /// Press [button], send a note, take the unit the pinned scope sheet offers,
  /// and return the `# scope:` line of the note that was shared.
  Future<String> reportThrough(WidgetTester tester, Finder button) async {
    await tester.tap(button);
    await settle(tester, rounds: 10);
    expect(find.text(l10n.reportDialogTitle), findsWidgets,
        reason: 'the button opens the Settings report dialog');

    await tester.enterText(
        find.byKey(const ValueKey('report-note')), 'Unknown unit');
    await tester.tap(find.byKey(const ValueKey('report-send')));
    await settle(tester, rounds: 10);

    // Pinned: the sheet offers this unit and no way out of it.
    expect(find.text(l10n.exportScopeAllDevices), findsNothing,
        reason: 'the report is pinned to the page\'s unit');
    final thisDevice = find.textContaining(RegExp(r'^This device'));
    expect(thisDevice, findsOneWidget);
    await tester.tap(thisDevice);
    await settle(tester, untilShared: true);

    expect(shared, hasLength(1));
    late String note;
    await tester.runAsync(() async {
      final bytes = await File(shared.single).readAsBytes();
      final entry = ZipDecoder()
          .decodeBytes(bytes)
          .singleWhere((f) => f.name == kReportNoteFileName);
      note = utf8.decode(entry.content as List<int>);
    });
    return note
        .split('\n')
        .firstWhere((l) => l.startsWith('# scope:'),
            orElse: () => fail('no `# scope:` line in the note'))
        .substring('# scope:'.length)
        .trim();
  }

  group('UnidentifiedView', () {
    testWidgets('E1 — offers the report, in the Settings row\'s words',
        (tester) async {
      await boot(tester);
      await pumpPage(tester, const UnidentifiedView(deviceId: _unsavedId));
      final button = find.byKey(const ValueKey('unidentified-report'));
      expect(button, findsOneWidget);
      expect(
          find.descendant(
              of: button, matching: find.text(l10n.settingsReportLabel)),
          findsOneWidget);
    });

    testWidgets('E2 — the report is for this unsaved unit', (tester) async {
      await boot(tester);
      expect(services.devices.isSaved(_unsavedId), isFalse,
          reason: 'the precondition: the unit on this page is not saved');
      await pumpPage(tester, const UnidentifiedView(deviceId: _unsavedId));

      final scope = await reportThrough(
          tester, find.byKey(const ValueKey('unidentified-report')));
      expect(scope, startsWith('device='));
      expect(scope, endsWith('/${shortDeviceHash(_unsavedId)}'));
      expect(scope, isNot(contains(shortDeviceHash('DEV-SAVED'))));
      expect(scope, isNot(contains(_unsavedId)),
          reason: 'the raw address is not the ident');
    });
  });

  group('ClassPendingView', () {
    testWidgets('E1 — still waiting: no report button yet', (tester) async {
      await boot(tester);
      final conn = _PendingConn(services.ble,
          settings: services.settings,
          waited: kClassPendingGrace + const Duration(milliseconds: 100));
      addTearDown(conn.dispose);
      await pumpPage(tester, const ClassPendingView(deviceId: _unsavedId),
          conn: conn);
      expect(find.text(l10n.classPendingTitle), findsOneWidget);
      expect(find.byKey(const ValueKey('class-pending-report')), findsNothing);
    });

    testWidgets('E1 — timed out: offers the report, in the Settings row\'s '
        'words', (tester) async {
      await boot(tester);
      final conn = _PendingConn(services.ble,
          settings: services.settings,
          waited: kClassPendingTimeout + const Duration(seconds: 1));
      addTearDown(conn.dispose);
      await pumpPage(tester, const ClassPendingView(deviceId: _unsavedId),
          conn: conn);
      final button = find.byKey(const ValueKey('class-pending-report'));
      expect(button, findsOneWidget);
      expect(
          find.descendant(
              of: button, matching: find.text(l10n.settingsReportLabel)),
          findsOneWidget);
      // The retry stays: it is the action that can change the answer.
      expect(find.text(l10n.classPendingRetryButton), findsOneWidget);
    });

    testWidgets('E2 — timed out: the report is for this unsaved unit',
        (tester) async {
      await boot(tester);
      final conn = _PendingConn(services.ble,
          settings: services.settings,
          waited: kClassPendingTimeout + const Duration(seconds: 1));
      addTearDown(conn.dispose);
      await pumpPage(tester, const ClassPendingView(deviceId: _unsavedId),
          conn: conn);

      final scope = await reportThrough(
          tester, find.byKey(const ValueKey('class-pending-report')));
      expect(scope, startsWith('device='));
      expect(scope, endsWith('/${shortDeviceHash(_unsavedId)}'));
      expect(scope, isNot(contains(shortDeviceHash('DEV-SAVED'))));
    });
  });
}
