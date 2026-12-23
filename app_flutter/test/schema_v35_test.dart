// Schema v35 — `idx_history_device` dropped (2026-12-24 review, DATA-08).
//
// `idx_history_device (device_id)` is a left prefix of `idx_history_device_ts
// (device_id, timestamp)`: every lookup the first can serve, the second can
// serve too, and every history row paid for a third index b-tree on each
// write. Before dropping it, this file asks SQLite — against the real schema,
// through the real repository methods — how each history query that filters
// on `device_id` is planned with the index and without it, and requires that
// none gets worse.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/recording_db.dart';

const _devA = 'AA:BB:CC:DD:EE:01';
const _devNew = '6F1C2A0E-0000-4000-8000-00000000C0DE';
const _devOld = '6F1C2A0E-0000-4000-8000-00000000AAAA';
const _demo = 'DEMO-battery';

/// The v34 index, exactly as v5 created it.
const _v34Index =
    'CREATE INDEX IF NOT EXISTS idx_history_device ON history (device_id)';

Future<String> _tempPath(String tag) async {
  final dir = await Directory.systemTemp.createTemp('osb_v35_$tag');
  addTearDown(() => dir.delete(recursive: true));
  return p.join(dir.path, 'db.sqlite');
}

Future<Set<String>> _historyIndexes(Database db) async {
  final rows = await db.rawQuery('PRAGMA index_list(history)');
  return {for (final r in rows) r['name'] as String};
}

Future<void> _seed(Database db) async {
  final batch = db.batch();
  final t0 = DateTime(2026, 3, 10, 9).millisecondsSinceEpoch;
  for (var i = 0; i < 300; i++) {
    for (final id in <String?>[_devA, _devNew, _devOld, _demo, null]) {
      if (id == _devOld && i > 100) continue;
      if (id == null && i > 20) continue;
      batch.insert(Db.tableHistory, <String, Object?>{
        'timestamp': t0 + i * 1000,
        'pvlt': 12.5 + i / 1000,
        'ampere': 1.0,
        'temperature': 25,
        'device_id': id,
        'samples': 1,
        'app_build': '0.7.51+26120168',
        'bucket_s': 1,
      });
    }
  }
  await batch.commit(noResult: true);
}

/// Every history read and delete that filters on `device_id`, issued through
/// the repository itself so the SQL is what the app runs. `insertSample`'s
/// lookup runs inside a transaction, which the recorder cannot follow, so its
/// statement is spelled out — the same text sqflite builds from its
/// `txn.query` call.
Future<List<(String, List<Object?>)>> _deviceQueries(Database db) async {
  final rec = RecordingDb(db);
  final repo = HistoryRepo(rec)
    ..idAliases = ((id) => id == _devNew ? const [_devOld] : const <String>[])
    ..exportPageSize = 50;
  final since = DateTime(2026, 3, 10, 9, 1);
  final until = DateTime(2026, 3, 10, 9, 4);
  await repo.querySamples(deviceId: _devA, limit: 100);
  await repo.querySamples(deviceId: _devA, since: since);
  await repo.querySamples(deviceId: _devNew, limit: 100); // IN (new, old)
  await repo.querySamples(attributedOnly: true, limit: 100);
  await repo.querySamplesWithDevice(deviceId: _devA, limit: 100);
  await repo.queryListBuckets(
      bucketMs: 60000, deviceId: _devA, since: since, until: until);
  await repo.queryListBuckets(bucketMs: 60000, deviceId: _devA, limit: 10);
  await repo.queryListBuckets(bucketMs: 60000, attributedOnly: true);
  await repo.queryBuckets(bucketMs: 3600000, deviceId: _devA, since: since);
  await repo.queryBuckets(bucketMs: 60000, deviceId: _devNew);
  await repo.aggregate(deviceId: _devA, since: since, until: until);
  await repo.aggregate(deviceId: _devA);
  await repo.aggregate(attributedOnly: true);
  await repo.countAttributed();
  await repo.deviceGroups();
  await repo.distinctDeviceIds();
  await repo.countUnattributed(since: since);
  await repo.countOtherDevices(_devA, since: since);
  for (final g in HistoryGranularity.values) {
    await repo.countExportRows(deviceId: _devA, granularity: g);
    await repo.exportCsv(deviceId: _devA, granularity: g);
    await repo.exportCsv(deviceId: _devNew, granularity: g);
    await repo.exportCsv(granularity: g);
  }
  await repo.distinctBucketWidths(deviceId: _devA);
  await repo.purgeDemoRows(deviceId: _demo);
  await repo.purgeDemoRows();
  return <(String, List<Object?>)>[
    ...rec.log.where((q) => q.$1.contains('device_id')),
    (
      'SELECT * FROM history WHERE timestamp = ? AND device_id = ? '
          'ORDER BY id DESC LIMIT 1',
      <Object?>[0, _devA]
    ),
    (
      'SELECT * FROM history WHERE timestamp = ? AND device_id IS NULL '
          'ORDER BY id DESC LIMIT 1',
      <Object?>[0]
    ),
  ];
}

Future<List<String>> _plan(Database db, (String, List<Object?>) q) async {
  final r = await db.rawQuery('EXPLAIN QUERY PLAN ${q.$1}', q.$2);
  return [for (final row in r) row['detail'] as String];
}

/// `idx_history_device` itself, not `idx_history_device_ts`.
final _single = RegExp(r'idx_history_device\b');

/// A plan line that reads the whole table rather than a part of it.
bool _fullScan(String line) =>
    line.startsWith('SCAN history') && !line.contains('INDEX');

void main() {
  setUpAll(sqfliteFfiInit);

  group('v35: idx_history_device is gone', () {
    /// A v34 file: a current database with the v34 index put back and
    /// `user_version` rolled back (the v29 test's method), holding rows.
    Future<String> v34(String tag) async {
      final path = await _tempPath('v34_$tag');
      final db = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      await db.db.execute(_v34Index);
      await _seed(db.db);
      await db.db.execute('PRAGMA user_version = 34');
      await db.close();
      return path;
    }

    test('a fresh install never creates it', () async {
      final db = await AppDatabase.open(
          path: await _tempPath('fresh'), factory: databaseFactoryFfi);
      addTearDown(db.close);
      expect(await _historyIndexes(db.db),
          {'idx_history_ts', 'idx_history_device_ts'});
      final v = (await db.db.rawQuery('PRAGMA user_version')).single;
      expect(v['user_version'], Db.schemaVersion);
      expect(Db.schemaVersion, greaterThanOrEqualTo(35));
    });

    test('an upgrade from v34 drops it, and keeps every row', () async {
      final path = await v34('up');
      final up = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      addTearDown(up.close);
      expect(await _historyIndexes(up.db),
          {'idx_history_ts', 'idx_history_device_ts'});
      final v = (await up.db.rawQuery('PRAGMA user_version')).single;
      expect(v['user_version'], Db.schemaVersion);
      final n = await up.db.rawQuery('SELECT COUNT(*) AS n FROM history');
      expect(n.single['n'], 300 * 3 + 101 + 21);
    });

    test('a v34 file that had already lost it upgrades too', () async {
      final path = await v34('gone');
      final raw = await databaseFactoryFfi.openDatabase(path);
      await raw.execute('DROP INDEX idx_history_device');
      await raw.close();
      final up = await AppDatabase.open(path: path, factory: databaseFactoryFfi);
      addTearDown(up.close);
      expect(await _historyIndexes(up.db),
          {'idx_history_ts', 'idx_history_device_ts'});
    });
  });

  group('before dropping it: no history query is planned worse without '
      'idx_history_device', () {
    test('every device-filtered query keeps a plan at least as good', () async {
      final appDb = await AppDatabase.open(
          path: await _tempPath('plans'), factory: databaseFactoryFfi);
      addTearDown(appDb.close);
      final db = appDb.db;
      await _seed(db);
      // The statements, captured once; the demo purges deleted rows, so the
      // plans are taken on a fresh copy of the data each way.
      final queries = await _deviceQueries(db);
      expect(queries.length, greaterThan(30));

      await db.delete(Db.tableHistory);
      await _seed(db);
      await db.execute(_v34Index);
      final withIt = [for (final q in queries) await _plan(db, q)];
      await db.execute('DROP INDEX IF EXISTS idx_history_device');
      final without = [for (final q in queries) await _plan(db, q)];

      var usedIt = 0;
      for (var i = 0; i < queries.length; i++) {
        final before = withIt[i];
        final after = without[i];
        final why = '${queries[i].$1}\n  with:    $before\n  without: $after';
        if (before.any((l) => _single.hasMatch(l))) usedIt++;
        // Worse = it now reads the whole table where it used to read a part,
        // or it now needs a temporary b-tree it did not need before.
        if (!before.any(_fullScan)) {
          expect(after.any(_fullScan), isFalse, reason: why);
        }
        for (final temp in after.where((l) => l.startsWith('USE TEMP'))) {
          expect(before, contains(temp), reason: why);
        }
        // And where the single-column index was used, the composite takes
        // over (or the query no longer needs a device index at all).
        if (before.any((l) => _single.hasMatch(l))) {
          expect(
              after.any((l) =>
                  l.contains('idx_history_device_ts') ||
                  l.contains('idx_history_ts')),
              isTrue,
              reason: why);
        }
      }
      expect(usedIt, greaterThan(0),
          reason: 'the comparison must include queries that used the index');
    });
  });
}
