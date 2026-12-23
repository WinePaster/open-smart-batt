// Review Q2 (FEAT-02) — the capacitor self-check result survives an app
// restart.
//
// THE DEFECT. Owner's ruling 2026-12-06 (analysis 2026.12.06-001) put one
// extra confirmation in front of re-checking a unit whose last check failed —
// a unit had been driven to its fifth failed check in one sitting and then
// refused the restore write. The memory behind that question lived in
// `ConnectionController` only ("in memory, never persisted"), so closing and
// reopening the app removed it, and the same unit could be failed again and
// again across launches without the question ever being asked twice.
//
// THE RULING. Owner ruling 2026-12-24 (review Q2): remember it. Per unit, the
// last outcome THIS PHONE saw (time, pass/fail, consecutive fails seen), in a
// table of its own keyed by the BLE id the guard already used (schema v34).
// The device page shows it under 檢測電容 and says it is this phone's record —
// the app cannot read the unit's own counter.
//
// What is pinned here:
//   1. a fail survives a restart (new services on the same file) and the guard
//      is on; through the real button the repeat question appears;
//   2. a pass clears the guard, as before, and that survives a restart too;
//   3. the streak: fails extend it, a pass resets it, a "found holding a fail
//      code" sighting does not count as another failure;
//   4. conservative before the database answers;
//   5. demo units leave no row; a rebind carries the row;
//   6. the device-page line for pass / fail / repeated fail / no record;
//   7. schema v34: an upgrade creates the table empty, same columns as fresh.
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
import 'package:open_smart_batt/demo/demo.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/db_settle.dart';

/// A healthy, classified capacitor on the link, named [unitId]. Writes are
/// accepted and go nowhere — nothing here runs a check to completion.
class _FakeBle extends BleService {
  final _telemetryOut = StreamController<TelemetrySample>.broadcast();
  final _linkOut = StreamController<BleLinkState>.broadcast();

  String? unitId;

  @override
  String? get connectedDeviceId => unitId;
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
  @override
  Future<void> writeCommand(List<int> bytes, {Duration? timeout}) async {}

  void emitHealthy() => _telemetryOut.add(TelemetrySample(
        timestamp: DateTime.now(),
        mode: CapacitorStatus.healthy,
        deviceType: kSuperCapacitorDeviceType,
        dealerCode: '01680217',
        pvlt: 13.2,
      ));
  void emitLink(BleLinkState s) => _linkOut.add(s);

  @override
  Future<void> dispose() async {
    await _telemetryOut.close();
    await _linkOut.close();
    await super.dispose();
  }
}

const _unit = 'AA:BB:CC:DD:EE:01';

Future<Set<String>> _columnsOf(Database db, String table) async {
  final info = await db.rawQuery('PRAGMA table_info($table)');
  return {for (final r in info) r['name'] as String};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  Future<String> tempDbPath(String tag) async {
    final dir = await Directory.systemTemp.createTemp('osb_selfcheck_$tag');
    addTearDown(() => dir.delete(recursive: true));
    return p.join(dir.path, 'app.db');
  }

  /// One "launch": services over the database file at [path].
  Future<AppServices> launch(String path, {_FakeBle? ble}) async {
    final db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
    return AppServices.create(appDatabase: db, ble: ble ?? _FakeBle());
  }

  Future<List<Map<String, Object?>>> rowsAt(String path) async {
    final db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
    try {
      return await db.db.query(Db.tableSelfCheck);
    } finally {
      await db.close();
    }
  }

  // ==========================================================================
  group('1–3. what survives a restart', () {
    test('🔴 a fail survives a restart, and the guard is on', () async {
      final path = await tempDbPath('fail');
      final first = await launch(path);
      expect(first.connection.selfCheckFailedBefore(_unit), isFalse,
          reason: 'the premise: nothing recorded yet');
      first.connection.noteSelfCheckResult(_unit, failed: true);
      expect(first.connection.selfCheckFailedBefore(_unit), isTrue);
      await first.dispose();

      // The restart: a NEW controller over the same file.
      final second = await launch(path);
      addTearDown(second.dispose);
      expect(second.connection.selfCheckFailedBefore(_unit), isTrue,
          reason: 'this is the whole ruling — the question must survive');
      final r = second.connection.selfCheckRecordFor(_unit)!;
      expect(r.failed, isTrue);
      expect(r.failStreak, 1);
      // Another unit is still asked once.
      expect(second.connection.selfCheckFailedBefore('AA:BB:CC:DD:EE:02'),
          isFalse);
    });

    test('a pass clears the guard, and the clear survives a restart too',
        () async {
      final path = await tempDbPath('pass');
      final first = await launch(path);
      first.connection.noteSelfCheckResult(_unit, failed: true);
      first.connection.noteSelfCheckResult(_unit, failed: false);
      expect(first.connection.selfCheckFailedBefore(_unit), isFalse,
          reason: "today's semantics: a pass clears the mark");
      await first.dispose();

      final second = await launch(path);
      addTearDown(second.dispose);
      expect(second.connection.selfCheckFailedBefore(_unit), isFalse);
      final r = second.connection.selfCheckRecordFor(_unit)!;
      expect(r.failed, isFalse, reason: 'kept as a pass, for the page line');
      expect(r.failStreak, 0);
    });

    test('the streak: fails extend it across restarts, a pass resets it',
        () async {
      final path = await tempDbPath('streak');
      var s = await launch(path);
      s.connection.noteSelfCheckResult(_unit, failed: true);
      await s.dispose();
      s = await launch(path);
      s.connection.noteSelfCheckResult(_unit, failed: true);
      expect(s.connection.selfCheckRecordFor(_unit)!.failStreak, 2,
          reason: 'the second fail this phone saw, in a later launch');
      await s.dispose();
      s = await launch(path);
      expect(s.connection.selfCheckRecordFor(_unit)!.failStreak, 2);
      s.connection.noteSelfCheckResult(_unit, failed: false);
      s.connection.noteSelfCheckResult(_unit, failed: true);
      expect(s.connection.selfCheckRecordFor(_unit)!.failStreak, 1,
          reason: 'a pass in between starts the count again');
      await s.dispose();
    });

    test('a unit FOUND holding a fail code turns the guard on without '
        'counting another failure', () async {
      final path = await tempDbPath('found');
      final s = await launch(path);
      addTearDown(s.dispose);
      // No record yet: the sighting is the first thing this phone knows.
      s.connection
          .noteSelfCheckResult(_unit, failed: true, foundHolding: true);
      expect(s.connection.selfCheckFailedBefore(_unit), isTrue);
      final first = s.connection.selfCheckRecordFor(_unit)!;
      expect(first.failStreak, 1);
      // Seen again (the restore button after a failed automatic restore):
      // the same failure, so neither the count nor the date moves.
      s.connection
          .noteSelfCheckResult(_unit, failed: true, foundHolding: true);
      final again = s.connection.selfCheckRecordFor(_unit)!;
      expect(again.failStreak, 1);
      expect(again.checkedAt, first.checkedAt);
    });
  });

  // ==========================================================================
  group('4. before the database answers', () {
    ConnectionController controllerWithRepo(Database db) => ConnectionController(
          _FakeBle(),
          settings: SettingsController(SettingsRepo(db)),
          selfChecks: SelfCheckRepo(db),
        );

    test('🔴 unknown ⇒ conservative; a failed read stays conservative',
        () async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      addTearDown(db.close);
      final c = controllerWithRepo(db.db);
      addTearDown(c.dispose);
      expect(c.selfCheckFailedBefore(_unit), isTrue,
          reason: 'not loaded yet: one extra question beats a silent guard');
      c.restoreSelfChecks(null);
      expect(c.selfCheckFailedBefore(_unit), isTrue,
          reason: 'the read failed: still unknown');
      c.restoreSelfChecks(const []);
      expect(c.selfCheckFailedBefore(_unit), isFalse,
          reason: 'known, and nothing recorded');
    });

    test("this run's own result wins over a later-arriving stored one",
        () async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      addTearDown(db.close);
      final c = controllerWithRepo(db.db);
      addTearDown(c.dispose);
      c.noteSelfCheckResult(_unit, failed: false);
      expect(c.selfCheckFailedBefore(_unit), isFalse,
          reason: 'a result this run saw is known, loaded or not');
      c.restoreSelfChecks([
        SelfCheckRecord(
            deviceId: _unit,
            checkedAt: DateTime(2026, 12, 1),
            failed: true,
            failStreak: 3),
      ]);
      expect(c.selfCheckFailedBefore(_unit), isFalse);
    });

    test('no repo (a harness): in-memory only, exactly as before', () async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      addTearDown(db.close);
      final c = ConnectionController(_FakeBle(),
          settings: SettingsController(SettingsRepo(db.db)));
      addTearDown(c.dispose);
      expect(c.selfCheckFailedBefore(_unit), isFalse);
      c.noteSelfCheckResult(_unit, failed: true);
      expect(c.selfCheckFailedBefore(_unit), isTrue);
    });
  });

  // ==========================================================================
  group('5. demo units and rebinds', () {
    test('🔴 a demo unit leaves no row (design 0097)', () async {
      final path = await tempDbPath('demo');
      final s = await launch(path);
      final demoId = DemoKind.values.first.id;
      expect(isDemoDeviceId(demoId), isTrue);
      s.connection.noteSelfCheckResult(demoId, failed: true);
      // The guard itself still works for the session.
      expect(s.connection.selfCheckFailedBefore(demoId), isTrue);
      // The repo refuses it too, should anything else ever call it.
      await s.selfCheckRepo.write(SelfCheckRecord(
          deviceId: demoId,
          checkedAt: DateTime.now(),
          failed: true,
          failStreak: 1));
      await s.dispose();
      expect(await rowsAt(path), isEmpty);
    });

    test('a rebind (design 0077) carries the record to the new id', () async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      addTearDown(db.close);
      final devices = DeviceRepo(db.db);
      final checks = SelfCheckRepo(db.db);
      await devices.upsertSavedDevice(const SavedDevice(id: 'old', alias: 'a'));
      await checks.write(SelfCheckRecord(
          deviceId: 'old',
          checkedAt: DateTime(2026, 12, 6),
          failed: true,
          failStreak: 2));
      expect(await devices.rebind('old', 'new'), isTrue);
      final all = await checks.readAll();
      expect(all.map((r) => r.deviceId), ['new']);
      expect(all.single.failStreak, 2);
    });
  });

  // ==========================================================================
  group('6. the device page', () {
    late AppServices services;
    late _FakeBle ble;

    Future<void> boot(WidgetTester tester, {String? path}) async {
      await tester.runAsync(() async {
        ble = _FakeBle()..unitId = _unit;
        services = path == null
            ? await AppServices.create(
                appDatabase: await AppDatabase.open(
                    path: inMemoryDatabasePath, factory: databaseFactoryFfi),
                ble: ble)
            : await launch(path, ble: ble);
        trackedServices = services;
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(services.dispose);
      });
    }

    Future<void> pumpOnline(WidgetTester tester) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsController>.value(
              value: services.settings),
          ChangeNotifierProvider<DeviceController>.value(
              value: services.devices),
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
          home: const Scaffold(
              body: SingleChildScrollView(child: CapacitorControls())),
        ),
      ));
      await tester.runAsync(() async {
        ble.emitLink(BleLinkState.ready);
        await Future<void>.delayed(Duration.zero);
        ble.emitHealthy();
        await Future<void>.delayed(Duration.zero);
      });
      await settleTracked(tester);
    }

    /// A stored record as the startup read would deliver it — no write, so
    /// the date is exactly the one given.
    void seed(bool failed, int streak) =>
        services.connection.restoreSelfChecks([
          SelfCheckRecord(
              deviceId: _unit,
              checkedAt: DateTime(2026, 12, 7, 9, 30),
              failed: failed,
              failStreak: streak),
        ]);

    final source = find.text('As recorded on this phone');

    testWidgets('no record → no line', (t) async {
      await boot(t);
      await pumpOnline(t);
      expect(find.textContaining('Last check'), findsNothing);
      expect(source, findsNothing);
    });

    testWidgets('pass → "Last check: 2026/12/07, passed"', (t) async {
      await boot(t);
      seed(false, 0);
      await pumpOnline(t);
      expect(find.text('Last check: 2026/12/07, passed'), findsOneWidget);
      expect(source, findsOneWidget,
          reason: "it must say whose record this is — not the unit's");
    });

    testWidgets('one fail → "did not pass", no count', (t) async {
      await boot(t);
      seed(true, 1);
      await pumpOnline(t);
      expect(find.text('Last check: 2026/12/07, did not pass'), findsOneWidget);
      expect(find.textContaining('in a row'), findsNothing);
      expect(source, findsOneWidget);
    });

    testWidgets('repeated fails → "(3 times in a row)"', (t) async {
      await boot(t);
      seed(true, 3);
      await pumpOnline(t);
      expect(
          find.text('Last check: 2026/12/07, did not pass (3 times in a row)'),
          findsOneWidget);
      expect(source, findsOneWidget);
    });

    testWidgets('zh copy', (t) async {
      final zh = await AppLocalizations.delegate.load(const Locale('zh'));
      expect(zh.capacitorSelfCheckLastPassed('2026/12/07'),
          '上次檢測：2026/12/07 通過');
      expect(zh.capacitorSelfCheckLastFailed('2026/12/07'),
          '上次檢測：2026/12/07 未通過');
      expect(zh.capacitorSelfCheckLastFailedStreak('2026/12/07', 2),
          '上次檢測：2026/12/07 未通過（連續 2 次）');
      expect(zh.capacitorSelfCheckLastSource, '這支手機記錄的結果');
    });

    testWidgets(
        '🔴 after a restart, the real button asks the repeat question',
        (t) async {
      // End to end: a fail recorded by one launch, the dialog shown by the
      // next — exactly the dialog a second check within one run gets.
      late String path;
      await t.runAsync(() async {
        path = await tempDbPath('ui_restart');
        final first = await launch(path);
        first.connection.noteSelfCheckResult(_unit, failed: true);
        await first.dispose();
      });
      await boot(t, path: path);
      await pumpOnline(t);
      expect(find.textContaining('did not pass'), findsOneWidget,
          reason: 'the line shows the remembered fail');

      await t.tap(find.byWidgetPredicate(
          (w) => w is ControlButton && w.label == 'Check Capacitor'));
      await t.pumpAndSettle();
      expect(find.text('This capacitor failed its last check'),
          findsOneWidget);
      expect(find.text('I understand — start it'), findsNothing);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
    });
  });

  // ==========================================================================
  group('7. schema v34', () {
    /// A v33 file: a current database with the v34 table taken back out and
    /// `user_version` rolled back (the v29 test's method).
    Future<String> v33(String tag) async {
      final path = await tempDbPath('v33_$tag');
      final db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      await db.db.execute('DROP TABLE ${Db.tableSelfCheck}');
      await db.db.insert(Db.tableSavedDevices,
          {'id': 'a', 'alias': 'a', 'product_class': 'supercapacitor'});
      await db.db.execute('PRAGMA user_version = 33');
      await db.close();
      return path;
    }

    test('an upgrade creates the table, empty; saved devices untouched',
        () async {
      final up = await AppDatabase.open(
          path: await v33('up'), factory: databaseFactoryFfi);
      addTearDown(up.close);
      final v = (await up.db.rawQuery('PRAGMA user_version')).single;
      expect(v['user_version'], Db.schemaVersion);
      expect(Db.schemaVersion, greaterThanOrEqualTo(34));
      expect(await up.db.query(Db.tableSelfCheck), isEmpty,
          reason: 'nothing to backfill: outcomes were never stored');
      expect(await up.db.query(Db.tableSavedDevices), hasLength(1));
    });

    test('upgraded and fresh tables have the same columns', () async {
      final up = await AppDatabase.open(
          path: await v33('parity'), factory: databaseFactoryFfi);
      addTearDown(up.close);
      final fresh = await AppDatabase.open(
          path: await tempDbPath('fresh'), factory: databaseFactoryFfi);
      addTearDown(fresh.close);
      expect(await _columnsOf(up.db, Db.tableSelfCheck),
          {'device_id', 'checked_at', 'failed', 'fail_streak'});
      expect(await _columnsOf(up.db, Db.tableSelfCheck),
          await _columnsOf(fresh.db, Db.tableSelfCheck));
    });

    test('an unreadable row is skipped, not fatal', () async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      addTearDown(db.close);
      await db.db.insert(Db.tableSelfCheck,
          {'device_id': 'x', 'checked_at': 'garbage', 'failed': 1});
      await db.db.insert(Db.tableSelfCheck,
          {'device_id': 'y', 'checked_at': 1, 'failed': 0});
      final all = await SelfCheckRepo(db.db).readAll();
      expect(all.map((r) => r.deviceId), ['y']);
    });
  });
}
