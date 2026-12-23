// Retention replaces the auto-log switch.
//
// The switch's only effect was whether history rows were written at all, so the
// people who turned it off were exactly the people who later could not produce
// data when asked. Recording is now unconditional and the user instead chooses
// how long it is KEPT.
//
// The properties worth pinning are the ones that could silently destroy data:
// the default must not prune, upgrading must not prune, and shortening the
// window must prune only what it claims to.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/settings_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  _logBudgetTests();

  setUpAll(sqfliteFfiInit);

  late AppDatabase appDb;
  setUp(() async {
    appDb = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
  });
  tearDown(() async => appDb.close());

  TelemetrySample at(DateTime t) => TelemetrySample(timestamp: t, pvlt: 12.5);

  group('RetentionPolicy', () {
    test('a FRESH INSTALL defaults to 90 days (design 0061 T8a)', () {
      // 🔴 Changed 2026-08-14, and only for phones that have never written a
      // settings row. Storage went from ~6 MB a year to ~360 MB a unit a year
      // (one row per second instead of one per minute), so `forever` stopped
      // being a free promise for somebody starting out.
      expect(AppSettings.defaults.retention, RetentionPolicy.days90);
      expect(RetentionPolicy.forever.maxAge, isNull);
    });

    test('🔴 T8b: an existing phone keeps `forever` through the upgrade', () {
      // The one thing in T8a that could cost somebody their data. `defaults`
      // must reach nobody who already has a stored value — including the
      // dealer's phones, which hold the largest histories and are exactly what
      // `forever` was chosen to protect.
      final stored = AppSettings.fromMap(const {'retention': 'forever'});
      expect(stored.retention, RetentionPolicy.forever);
      // And a row written before the column existed reads as `forever` too,
      // not as the new default — an upgrade may not re-decide for anybody.
      expect(AppSettings.fromMap(const <String, Object?>{}).retention,
          RetentionPolicy.forever);
    });

    test('windows match their names', () {
      expect(RetentionPolicy.days30.maxAge, const Duration(days: 30));
      expect(RetentionPolicy.days90.maxAge, const Duration(days: 90));
      expect(RetentionPolicy.days365.maxAge, const Duration(days: 365));
    });

    test('an unreadable stored value falls back to forever, not to pruning',
        () {
      // A corrupt or future value must never be interpreted as "delete things".
      final s = AppSettings.fromMap(const {'retention': 'not-a-policy'});
      expect(s.retention, RetentionPolicy.forever);
    });
  });

  group('pruning', () {
    Future<List<DateTime>> stamps(HistoryRepo r) async =>
        (await r.querySamples()).map((s) => s.timestamp).toList();

    test('forever keeps everything', () async {
      final history = HistoryRepo(appDb.db);
      final repo = SettingsRepo(appDb.db);
      // 🔴 Stored explicitly since 2026-08-14: `load()` on an empty database
      // now yields the FRESH-INSTALL default of 90 days (design 0061 T8a), so a
      // test about `forever` has to be a test about a phone that has chosen it
      // — which is what every existing user is.
      await repo.saveSettings(
          AppSettings.defaults.copyWith(retention: RetentionPolicy.forever));
      final settings = SettingsController(repo, history: history);
      await settings.load();
      expect(settings.settings.retention, RetentionPolicy.forever);
      final old = DateTime.now().subtract(const Duration(days: 400));
      await history.insertSample(at(old));
      await history.insertSample(at(DateTime.now()));

      await settings.pruneHistory();
      expect(await history.count(), 2);
    });

    test('🔴 T8b end to end: a stored `forever` survives a real load + prune',
        () async {
      // The T8b acceptance from the other side: not "the model reads it back"
      // but "the launch path does not delete this user's data". Rows 400 days
      // old are what an upgrade would silently take.
      final history = HistoryRepo(appDb.db);
      final repo = SettingsRepo(appDb.db);
      await repo.saveSettings(
          AppSettings.defaults.copyWith(retention: RetentionPolicy.forever));
      await history.insertSample(
          at(DateTime.now().subtract(const Duration(days: 400))));

      final settings = SettingsController(repo, history: history);
      await settings.load();
      await settings.pruneHistory();

      expect(await history.count(), 1);
      expect(settings.settings.retention, RetentionPolicy.forever,
          reason: 'nothing on the launch path may rewrite a stored choice');
    });

    test('a 30-day window drops older rows and keeps the ones inside it',
        () async {
      final history = HistoryRepo(appDb.db);
      final settings = SettingsController(SettingsRepo(appDb.db),
          history: history);
      await settings.load();

      final now = DateTime.now();
      final keep = now.subtract(const Duration(days: 29));
      final drop = now.subtract(const Duration(days: 31));
      await history.insertSample(at(keep));
      await history.insertSample(at(drop));

      await settings.setRetention(RetentionPolicy.days30);

      final left = await stamps(history);
      expect(left, hasLength(1));
      expect(left.single.millisecondsSinceEpoch, keep.millisecondsSinceEpoch,
          reason: 'the row inside the window must survive');
    });

    test('setRetention applies immediately, not at next launch', () async {
      // The user picked "30 days" expecting the old rows to be gone now.
      final history = HistoryRepo(appDb.db);
      final settings = SettingsController(SettingsRepo(appDb.db),
          history: history);
      await settings.load();
      await history
          .insertSample(at(DateTime.now().subtract(const Duration(days: 90))));

      await settings.setRetention(RetentionPolicy.days30);
      expect(await history.count(), 0);
    });
  });

  group('shrink impact (Owner ruling 2026-12-24, review Q9)', () {
    // What the Settings confirmation is built on. The screen asks only when
    // this is non-null, so a wrong null silently deletes and a wrong non-null
    // trains people to tap through a dialog that says "delete 0 rows".
    Future<SettingsController> withRetention(RetentionPolicy r) async {
      final repo = SettingsRepo(appDb.db);
      await repo.saveSettings(AppSettings.defaults.copyWith(retention: r));
      final settings =
          SettingsController(repo, history: HistoryRepo(appDb.db));
      await settings.load();
      return settings;
    }

    test('counts exactly what the prune then deletes, from the same now',
        () async {
      final history = HistoryRepo(appDb.db);
      final settings = await withRetention(RetentionPolicy.forever);
      final now = DateTime.now();
      for (final d in [10, 31, 45, 400]) {
        await history.insertSample(at(now.subtract(Duration(days: d))));
      }
      final impact = await settings.retentionShrinkImpact(
          RetentionPolicy.days30, now: now);
      expect(impact, isNotNull);
      expect(impact!.rows, 3);
      expect(impact.cutoff, now.subtract(const Duration(days: 30)));
      expect(await history.countOlderThan(impact.cutoff), 3);

      await settings.setRetention(RetentionPolicy.days30, now: now);
      expect(await history.count(), 1);
    });

    test('lengthening is never a question', () async {
      final history = HistoryRepo(appDb.db);
      final settings = await withRetention(RetentionPolicy.days30);
      final now = DateTime.now();
      await history.insertSample(at(now.subtract(const Duration(days: 400))));
      for (final r in [RetentionPolicy.days90, RetentionPolicy.days365,
          RetentionPolicy.forever]) {
        expect(await settings.retentionShrinkImpact(r, now: now), isNull,
            reason: '$r is longer than 30 days');
      }
      expect(
          await settings.retentionShrinkImpact(RetentionPolicy.days30,
              now: now),
          isNull,
          reason: 'the same period is not a change');
    });

    test('shortening with nothing that old is not a question', () async {
      final history = HistoryRepo(appDb.db);
      final settings = await withRetention(RetentionPolicy.forever);
      final now = DateTime.now();
      await history.insertSample(at(now.subtract(const Duration(days: 5))));
      expect(
          await settings.retentionShrinkImpact(RetentionPolicy.days30,
              now: now),
          isNull);
    });

    test('the cutoff has one source', () {
      final now = DateTime(2026, 12, 24, 14, 5);
      expect(SettingsController.retentionCutoff(RetentionPolicy.days30, now),
          DateTime(2026, 11, 24, 14, 5));
      expect(SettingsController.retentionCutoff(RetentionPolicy.forever, now),
          isNull);
    });
  });

  group('schema v9 migration (v8 → v9)', () {
    test('an upgrading user gets forever — including one who had auto-log off',
        () async {
      final dir = await Directory.systemTemp.createTemp('osb_v9');
      addTearDown(() => dir.delete(recursive: true));
      final path = p.join(dir.path, 'v8.db');
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 8,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE settings (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                auto_reconnect INTEGER NOT NULL DEFAULT 1,
                poll_interval_ms INTEGER NOT NULL DEFAULT 1000,
                background_keep_alive INTEGER NOT NULL DEFAULT 0,
                background_monitoring INTEGER NOT NULL DEFAULT 1,
                dark_theme INTEGER NOT NULL DEFAULT 1, theme_mode TEXT,
                lang TEXT NOT NULL DEFAULT 'zhHant',
                temp_unit TEXT NOT NULL DEFAULT 'celsius',
                auto_log INTEGER NOT NULL DEFAULT 1,
                raw_packet_log INTEGER NOT NULL DEFAULT 0,
                log_max_bytes INTEGER NOT NULL DEFAULT ${5 * 1024 * 1024}
              )''');
            await db.execute('''
              CREATE TABLE history (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                timestamp INTEGER NOT NULL, pvlt REAL, svlt REAL, ampere REAL,
                temperature INTEGER, dvol1 REAL, dvol2 REAL, dvol3 REAL,
                dvol4 REAL, soh INTEGER, mode INTEGER, twf INTEGER,
                serial TEXT, soc INTEGER, device_id TEXT, samples INTEGER,
                app_build TEXT
              )''');
            await db.execute('''
              CREATE TABLE diag_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                timestamp INTEGER NOT NULL, direction TEXT NOT NULL,
                hex TEXT NOT NULL, note TEXT, device_id TEXT,
                session_id INTEGER, app_build TEXT
              )''');
            await db.execute('''
              CREATE TABLE saved_devices (
                id TEXT PRIMARY KEY, alias TEXT, name TEXT NOT NULL DEFAULT '',
                stale INTEGER NOT NULL DEFAULT 0,
                product_class TEXT NOT NULL DEFAULT 'unknown'
              )''');
          },
        ),
      );
      // Someone who had deliberately switched recording OFF, with history from
      // before they did so.
      await legacy.insert('settings', {'id': 1, 'auto_log': 0});
      await legacy.insert('history',
          {'timestamp': DateTime.now().millisecondsSinceEpoch, 'pvlt': 12.5});
      await legacy.close();

      final upgraded =
          await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      addTearDown(upgraded.close);

      final row = (await upgraded.db.query('settings')).single;
      expect(row['retention'], 'forever',
          reason: 'upgrading must never start deleting history');
      expect(row['auto_log'], 0,
          reason: 'the dead column stays put — SQLite cannot drop it here');
      expect(await HistoryRepo(upgraded.db).count(), 1,
          reason: 'their existing rows survive the upgrade');
    });
  });
}

// ---------------------------------------------------------------------------
// Diagnostic-log budget (2026-07-29: 5/20 MB -> 20/100 MB)
// ---------------------------------------------------------------------------
//
// Raising the options is trivial; the part that can break silently is the
// EXISTING user. `SegmentedControl` matches on `==`, so a stored budget that is
// no longer offered leaves the control with nothing selected — which reads as a
// broken screen, not a stale preference. These pin the normalisation.
void _logBudgetTests() {
  group('log budget options (50 MB / 100 MB / unlimited)', () {
    test('the offered set is exactly 50 MB, 100 MB and unlimited', () {
      // 50 MB added 2026-11-16 (owner ruling); the default did not move.
      expect(AppSettings.logMaxBytesOptions, [
        50 * 1024 * 1024,
        100 * 1024 * 1024,
        AppSettings.unlimitedLogBytes,
      ]);
      // Default raised 20 → 100 MB on 2026-08-11: a 20 MB cap rotated away a
      // field device's ten oldest sessions before they could be exported.
      // Unlimited replaced 20 the same day, but the DEFAULT stays finite —
      // unbounded growth is a choice, not an inheritance.
      expect(AppSettings.defaultLogMaxBytes, 100 * 1024 * 1024);
    });

    test('legacy 5 MB and 20 MB rows normalise to the new default', () {
      // 5 MB was the pre-2026-07-29 default; 20 MB was offered until
      // 2026-08-11. Left alone either would render an unselected control.
      for (final legacy in [5 * 1024 * 1024, 20 * 1024 * 1024]) {
        final s = AppSettings.fromMap({'log_max_bytes': legacy});
        expect(s.logMaxBytes, AppSettings.defaultLogMaxBytes);
        expect(AppSettings.logMaxBytesOptions.contains(s.logMaxBytes), isTrue);
      }
    });

    test('50 MB round-trips and trims to 50 MB', () {
      final s = AppSettings.fromMap({'log_max_bytes': 50 * 1024 * 1024});
      expect(s.logMaxBytes, 50 * 1024 * 1024);
      expect(s.logTrimBudget, 50 * 1024 * 1024);
    });

    test('100 MB round-trips', () {
      final s = AppSettings.fromMap({'log_max_bytes': 100 * 1024 * 1024});
      expect(s.logMaxBytes, 100 * 1024 * 1024);
    });

    test('unlimited round-trips and yields a null trim budget', () {
      final s = AppSettings.fromMap(
          {'log_max_bytes': AppSettings.unlimitedLogBytes});
      expect(s.logMaxBytes, AppSettings.unlimitedLogBytes);
      // null is LogRepo.insertLog's existing "don't trim" contract — the
      // whole feature hangs on this getter, so pin it here.
      expect(s.logTrimBudget, isNull);
    });

    test('a finite budget passes through logTrimBudget untouched', () {
      final s = AppSettings.fromMap({'log_max_bytes': 100 * 1024 * 1024});
      expect(s.logTrimBudget, 100 * 1024 * 1024);
    });

    test('a missing or nonsense value falls back to the default', () {
      expect(AppSettings.fromMap({}).logMaxBytes,
          AppSettings.defaultLogMaxBytes);
      expect(AppSettings.fromMap({'log_max_bytes': 7}).logMaxBytes,
          AppSettings.defaultLogMaxBytes);
    });

    test('every offered option is selectable without normalisation', () {
      // Guards the next person who edits the list but forgets fromMap.
      for (final v in AppSettings.logMaxBytesOptions) {
        expect(AppSettings.fromMap({'log_max_bytes': v}).logMaxBytes, v);
      }
    });
  });
}
