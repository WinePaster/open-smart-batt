// Review Q11 (UXF-02) — the 「標記你正在做的事」 bar is opt-in.
//
// THE DEFECT. `CaptureMarkBar` was gated on raw packet logging alone, on the
// premise that a phone logging raw packets belongs to someone helping with the
// research. Schema v32 turned the raw log ON for everyone (owner ruling
// 2026-11-25), so the premise went and every owner had a research tool pinned
// under the last card of every device page.
//
// THE RULING. Owner ruling 2026-12-24 (review Q11): show it only when a new
// setting 「顯示標記列」 is on (default off, new installs and upgrades alike),
// and keep the raw-log gate — a mark with no packets beside it correlates with
// nothing, so turning the new switch on must never bring the bar back without
// the log.
//
// What is pinned here:
//   1. the bar: defaults (raw on, switch off) → absent; switch on + raw on →
//      present; switch on + raw off → absent;
//   2. the Settings row: enabled with raw on and it writes the setting; with
//      raw off it is disabled and its sub line says why;
//   3. the model and schema v34: default off, odd rows read off, round-trips,
//      survives an unrelated save, and an upgraded database comes up off with
//      the same settings columns as a fresh one.
//
// CLEAN-ROOM: expectations derive from this project's own source.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/dashboard/capture_mark_bar.dart';
import 'package:open_smart_batt/ui/settings/settings_screen.dart';
import 'package:open_smart_batt/ui/widgets/industrial.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/db_settle.dart';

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

  void emitLink(BleLinkState s) => _linkOut.add(s);

  @override
  Future<void> dispose() async {
    await _telemetryOut.close();
    await _linkOut.close();
    await super.dispose();
  }
}

Future<Set<String>> _columnsOf(Database db, String table) async {
  final info = await db.rawQuery('PRAGMA table_info($table)');
  return {for (final r in info) r['name'] as String};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late AppServices services;
  late _StubBle ble;

  Future<void> boot(WidgetTester tester) async {
    await tester.runAsync(() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      ble = _StubBle();
      services = await AppServices.create(appDatabase: db, ble: ble);
      trackedServices = services;
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(services.dispose);
    });
  }

  Future<void> setSettings(WidgetTester tester,
      {required bool rawLog, required bool markBar}) async {
    await tester.runAsync(() async {
      await services.settings.setRawPacketLog(rawLog);
      await services.settings.setShowMarkBar(markBar);
    });
    await settleDb(tester, services);
  }

  Widget host(Widget home) => MultiProvider(
        providers: [
          Provider<AppServices>.value(value: services),
          Provider<BleService>.value(value: services.ble),
          Provider<LogRepo>.value(value: services.logRepo),
          ChangeNotifierProvider<SettingsController>.value(
              value: services.settings),
          ChangeNotifierProvider<DeviceController>.value(
              value: services.devices),
          ChangeNotifierProvider<ConnectionController>.value(
              value: services.connection),
          ChangeNotifierProvider<TelemetryController>.value(
              value: services.telemetry),
          ChangeNotifierProvider<AlertController>.value(
              value: services.alerts),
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

  // ==========================================================================
  group('1. the bar', () {
    /// Online, because the bar also hides itself with no link — and a test
    /// that proved "absent" against an offline controller would prove nothing
    /// about the new gate.
    Future<void> pumpBar(WidgetTester tester) async {
      ble.connected = 'DEV-1';
      await tester.runAsync(() async => ble.emitLink(BleLinkState.ready));
      await settleDb(tester, services);
      expect(services.connection.isOnline, isTrue,
          reason: 'the premise: a live link, so only the settings decide');
      await tester.pumpWidget(host(const Scaffold(
        body: Column(children: [Spacer(), CaptureMarkBar()]),
      )));
      await tester.pump();
    }

    testWidgets('🔴 defaults: raw log on, switch off → no bar', (t) async {
      await boot(t);
      // The state every owner is in after this change: raw log ON (default
      // since v32), the new switch OFF (default, v34).
      expect(services.settings.rawPacketLog, isTrue);
      expect(services.settings.showMarkBar, isFalse);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await pumpBar(t);
      expect(find.text(l10n.captureMarkHeading), findsNothing);
    });

    testWidgets('switch on + raw log on → the bar shows', (t) async {
      await boot(t);
      await setSettings(t, rawLog: true, markBar: true);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await pumpBar(t);
      expect(find.text(l10n.captureMarkHeading), findsOneWidget);
    });

    testWidgets('🔴 switch on + raw log OFF → still no bar', (t) async {
      // The invariant the switch must not override: a mark with no packets
      // beside it correlates with nothing.
      await boot(t);
      await setSettings(t, rawLog: false, markBar: true);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await pumpBar(t);
      expect(find.text(l10n.captureMarkHeading), findsNothing);
    });

    testWidgets('it follows the switch live, both ways', (t) async {
      await boot(t);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await pumpBar(t);
      expect(find.text(l10n.captureMarkHeading), findsNothing);
      await setSettings(t, rawLog: true, markBar: true);
      await t.pump();
      expect(find.text(l10n.captureMarkHeading), findsOneWidget);
      await setSettings(t, rawLog: true, markBar: false);
      await t.pump();
      expect(find.text(l10n.captureMarkHeading), findsNothing);
    });
  });

  // ==========================================================================
  group('2. the Settings row', () {
    Future<AppLocalizations> pumpSettings(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 8000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host(const Scaffold(body: SettingsScreen())));
      await tester.pump();
      await settleDb(tester, services);
      await tester.pump();
      return AppLocalizations.delegate.load(const Locale('en'));
    }

    Finder rowFor(AppLocalizations l10n) => find.ancestor(
        of: find.textContaining(l10n.settingsShowMarkBarLabel,
            findRichText: true),
        matching: find.byType(SettingsRow));

    Switch switchIn(WidgetTester tester, Finder row) => tester.widget<Switch>(
        find.descendant(of: row, matching: find.byType(Switch)));

    testWidgets('sits directly under the raw-log row', (t) async {
      await boot(t);
      final l10n = await pumpSettings(t);
      final labels = t
          .widgetList<SettingsRow>(find.byType(SettingsRow))
          .map((r) => r.label)
          .toList();
      final raw = labels.indexOf(l10n.settingsRawPacketLogLabel);
      expect(raw, greaterThanOrEqualTo(0));
      expect(labels[raw + 1], l10n.settingsShowMarkBarLabel);
    });

    testWidgets('raw log on: enabled, off by default, and it writes',
        (t) async {
      await boot(t);
      final l10n = await pumpSettings(t);
      final row = rowFor(l10n);
      expect(row, findsOneWidget);
      expect(find.descendant(
              of: row, matching: find.text(l10n.settingsShowMarkBarSub)),
          findsOneWidget);
      final sw = switchIn(t, row);
      expect(sw.value, isFalse);
      expect(sw.onChanged, isNotNull);

      await t.tap(find.descendant(of: row, matching: find.byType(Switch)));
      await settleDb(t, services);
      await t.pump();
      expect(services.settings.showMarkBar, isTrue);
      late AppSettings stored;
      await t.runAsync(() async {
        stored = await services.settingsRepo.loadSettings();
      });
      expect(stored.showMarkBar, isTrue, reason: 'persisted, not only held');
    });

    testWidgets('🔴 raw log off: disabled, and the sub line says why',
        (t) async {
      await boot(t);
      await setSettings(t, rawLog: false, markBar: true);
      final l10n = await pumpSettings(t);
      final row = rowFor(l10n);
      final sw = switchIn(t, row);
      expect(sw.onChanged, isNull, reason: 'cannot be flipped');
      expect(sw.value, isTrue, reason: 'shows the STORED switch');
      expect(find.descendant(
              of: row,
              matching: find.text(l10n.settingsShowMarkBarNeedsRawLog)),
          findsOneWidget);
      expect(find.descendant(
              of: row, matching: find.text(l10n.settingsShowMarkBarSub)),
          findsNothing);
    });
  });

  // ==========================================================================
  group('3. model and schema v34', () {
    test('model: default off; old/odd rows read off; round-trips', () {
      expect(AppSettings.defaults.showMarkBar, isFalse);
      for (final m in <Map<String, Object?>>[
        {},
        {'show_mark_bar': null},
        {'show_mark_bar': 0},
        {'show_mark_bar': 'yes'},
      ]) {
        expect(AppSettings.fromMap(m).showMarkBar, isFalse, reason: '$m');
      }
      final on = AppSettings.defaults.copyWith(showMarkBar: true);
      expect(on.toMap()['show_mark_bar'], 1);
      expect(AppSettings.fromMap(on.toMap()).showMarkBar, isTrue);
      expect(AppSettings.defaults.toMap()['show_mark_bar'], 0);
    });

    /// A v33 database: a current one with `show_mark_bar` taken back out of
    /// the settings table and `user_version` rolled back (the v28 test's
    /// method — sharing `_createStatements` would make the upgrade pass
    /// whatever it did).
    Future<String> v33(String tag) async {
      final dir = await Directory.systemTemp.createTemp('osb_v34_$tag');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'v33.db');
      final current =
          await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      await current.db.execute('ALTER TABLE settings RENAME TO settings_old');
      final info = await current.db.rawQuery('PRAGMA table_info(settings_old)');
      final defs = [
        for (final r in info)
          if (r['name'] != 'show_mark_bar')
            [
              r['name'],
              r['type'],
              if (r['pk'] == 1) 'PRIMARY KEY',
              if (r['notnull'] == 1) 'NOT NULL',
              if (r['dflt_value'] != null) 'DEFAULT ${r['dflt_value']}',
            ].join(' '),
      ];
      await current.db.execute('CREATE TABLE settings (${defs.join(', ')})');
      await current.db.execute('DROP TABLE settings_old');
      await current.db.insert('settings', {
        'id': 1,
        'raw_packet_log': 1,
        'poll_interval_ms': 500,
        'allow_landscape': 1,
      });
      await current.db.execute('PRAGMA user_version = 33');
      expect(await _columnsOf(current.db, 'settings'),
          isNot(contains('show_mark_bar')));
      await current.close();
      return path;
    }

    test('🔴 an upgraded install comes up with the bar OFF, and keeps the rest',
        () async {
      final up = await AppDatabase.open(
          path: await v33('up'), factory: databaseFactoryFfi);
      addTearDown(up.close);
      final v = (await up.db.rawQuery('PRAGMA user_version')).single;
      expect(v['user_version'], Db.schemaVersion);
      expect(Db.schemaVersion, greaterThanOrEqualTo(34));
      final row = (await up.db.query('settings')).single;
      expect(row['show_mark_bar'], 0);
      final s = await SettingsRepo(up.db).loadSettings();
      expect(s.showMarkBar, isFalse);
      // A real row, not a fall-through to defaults.
      expect(s.rawPacketLog, isTrue);
      expect(s.pollIntervalMs, 500);
      expect(s.allowLandscape, isTrue);
    });

    test('fresh and upgraded settings tables have the same columns', () async {
      final up = await AppDatabase.open(
          path: await v33('parity'), factory: databaseFactoryFfi);
      addTearDown(up.close);
      final dir = await Directory.systemTemp.createTemp('osb_v34_fresh');
      addTearDown(() => dir.delete(recursive: true));
      final fresh = await AppDatabase.open(
          path: p.join(dir.path, 'fresh.db'), factory: databaseFactoryFfi);
      addTearDown(fresh.close);
      expect(await _columnsOf(up.db, 'settings'),
          await _columnsOf(fresh.db, 'settings'));
    });

    test('persists, and survives an unrelated settings save', () async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      addTearDown(db.close);
      final repo = SettingsRepo(db.db);
      final c = SettingsController(repo);
      await c.load();
      expect(c.showMarkBar, isFalse);
      await c.setShowMarkBar(true);
      expect((await repo.loadSettings()).showMarkBar, isTrue);
      await c.setPollIntervalMs(2000);
      final after = await repo.loadSettings();
      expect(after.showMarkBar, isTrue);
      expect(after.pollIntervalMs, 2000);
      await c.setShowMarkBar(false);
      expect((await repo.loadSettings()).showMarkBar, isFalse);
    });
  });
}
