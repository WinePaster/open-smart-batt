// 2026-12-24 review (DATA-03) — the history CSV export, pinned byte for byte
// BEFORE its paging is rewritten.
//
// The exported file is a contract: `tools/verify_history.py` compares it with
// raw packet logs, and users send it as evidence. Changing how the rows are
// FETCHED (LIMIT/OFFSET → a cursor) must not change one byte of what is
// WRITTEN, preamble included. So these goldens were captured from the
// LIMIT/OFFSET code, and every case must reproduce them at several page sizes.
//
// The fixture exercises what paging can get wrong:
//   * several units, plus rows with no unit (schema-v4 era) and a demo unit
//     (never exported);
//   * ordering ties — two units at the same instant, and two rows of ONE unit
//     at the same instant (a second split across two write batches);
//   * a row written out of time order (a clock stepped back);
//   * a minute holding more rows than a page, so minute windows straddle page
//     boundaries;
//   * a half-open time range that cuts through minutes;
//   * the per-device scope, including a rebound unit whose older rows are
//     keyed by a former id (the `IN (…)` shape of `_scope`).
//
// Timestamps are built from LOCAL wall-clock times, so the ISO strings and the
// local-minute buckets in the goldens are the same in every time zone with a
// whole-hour offset (the export cuts minutes at the viewer's offset).
//
// Goldens live in test/goldens/export_paging/. To regenerate them (only ever
// on purpose, and the diff then has to be read):
//
//   EXPORT_PAGING_GOLDEN_UPDATE=1 flutter test test/export_paging_equivalence_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _dir = 'test/goldens/export_paging';
final bool _update = Platform.environment['EXPORT_PAGING_GOLDEN_UPDATE'] == '1';

const _devA = 'AA:BB:CC:DD:EE:01'; // battery
const _devB = 'AA:BB:CC:DD:EE:02'; // super-capacitor: its ampere is blanked
const _devNew = '6F1C2A0E-0000-4000-8000-00000000C0DE'; // rebound unit, today's id
const _devOld = '6F1C2A0E-0000-4000-8000-00000000AAAA'; // ... and its former id
const _demo = 'DEMO-battery';

/// The page sizes every case is exported at. 1 and 2 put a page boundary
/// between every pair of tied rows; 7 splits minutes; 5000 is the default,
/// where the whole fixture is one page.
const _pageSizes = <int>[1, 2, 7, 5000];

/// Seed the fixture. Insertion order is part of it (it decides `id`), so it is
/// spelled out rather than generated in any clever way.
Future<void> _seed(Database db) async {
  final batch = db.batch();
  void row(DateTime at, String? device, int s,
      {int bucketS = 1, int? samples, String? build, bool capacitor = false}) {
    batch.insert(Db.tableHistory, <String, Object?>{
      'timestamp': at.millisecondsSinceEpoch,
      'pvlt': 12.0 + (s * 7 % 13) * 0.0137 + s * 0.001,
      'svlt': s % 7 == 0 ? null : 13.1 + s * 0.003,
      'ampere': capacitor ? 0.0 : ((s * 5) % 11 - 5) * 0.37,
      'temperature': 20 + s % 9,
      'dvol1': capacitor ? 2.5 + s * 0.0011 : null,
      'dvol2': capacitor ? 2.51 + s * 0.0013 : null,
      'dvol3': capacitor ? 2.49 + s * 0.0017 : null,
      'dvol4': capacitor ? 2.52 + s * 0.0019 : null,
      'soh': 90 + s % 5,
      'mode': s % 17 == 0 ? 2 : 0,
      'twf': s % 23 == 0 ? 4 : 0,
      'serial': capacitor ? '0005678' : '0001234',
      'soc': 50 + s % 40,
      'device_id': device,
      'samples': samples,
      'app_build': build,
      'speed': s % 4 == 0 ? s * 0.25 : null,
      'accel': s % 4 == 0 ? -0.05 * (s % 3) : null,
      'g_long': s % 6 == 0 ? 0.01 * s : null,
      'g_lat': s % 6 == 0 ? -0.02 * s : null,
      'bucket_s': bucketS,
    });
  }

  // 1. Rows with no unit, recorded as minute averages before attribution
  //    existed — no samples, no build. The last one shares a minute with the
  //    per-second rows below, so a NULL group sits beside unit groups.
  for (var m = 0; m < 6; m++) {
    row(DateTime(2026, 3, 10, 9, 50 + m), null, 100 + m, bucketS: 60);
  }
  row(DateTime(2026, 3, 10, 9, 58), null, 120, bucketS: 60);

  // 2. The rebound unit's older minute rows, keyed by its FORMER id.
  for (var m = 0; m < 6; m++) {
    row(DateTime(2026, 3, 10, 9, 52 + m), _devOld, 200 + m,
        bucketS: 60, samples: 30 + 5 * m, build: '0.7.40+26083100');
  }

  // 3. Per-second rows, 09:58:30 .. 09:60:09, interleaved as a phone with two
  //    links writes them.
  final start = DateTime(2026, 3, 10, 9, 58, 30);
  for (var s = 0; s < 100; s++) {
    final at = start.add(Duration(seconds: s));
    final build = s < 50 ? '0.7.50+26112993' : '0.7.51+26120168';
    final n = s % 9 == 0 ? null : 1 + s % 4;
    row(at, _devA, s, samples: n, build: build);
    // The same second split across two write batches: a second row for the
    // same unit and the same instant, inserted later (higher id).
    if (s % 10 == 0) row(at, _devA, s + 1000, samples: 1, build: build);
    row(at, _devB, s, samples: 2, build: build, capacitor: true);
    if (s % 3 == 0) row(at, _devNew, s + 500, samples: 1, build: build);
    if (s % 5 == 0) row(at, _demo, s, samples: 1, build: build);
  }

  // 4. Written out of time order — the phone's clock stepped back. Higher id,
  //    earlier timestamp, inside minutes that already hold rows.
  row(DateTime(2026, 3, 10, 9, 59, 15, 500), _devA, 77,
      samples: 3, build: '0.7.51+26120168');
  row(DateTime(2026, 3, 10, 10, 0, 5), _devB, 78,
      samples: 2, build: '0.7.51+26120168', capacitor: true);
  await batch.commit(noResult: true);
}

/// One export to pin: a scope, with or without the provenance preamble.
class _Case {
  const _Case(this.name,
      {this.deviceId, this.since, this.until, this.header = true});
  final String name;
  final String? deviceId;
  final DateTime? since;
  final DateTime? until;
  final bool header;
}

final _cases = <_Case>[
  const _Case('all'),
  _Case('range',
      since: DateTime(2026, 3, 10, 9, 58, 45),
      until: DateTime(2026, 3, 10, 10, 0, 20)),
  const _Case('device_a', deviceId: _devA),
  _Case('device_b_range',
      deviceId: _devB,
      since: DateTime(2026, 3, 10, 9, 59),
      until: DateTime(2026, 3, 10, 10, 1)),
  const _Case('rebound', deviceId: _devNew),
  const _Case('bare', header: false),
];

String _label(String? id) => switch (id) {
      _devA => '0001234',
      _devB => '機車黑盒子',
      _devNew => 'rebound-unit',
      _ => 'other',
    };

ProductClass _class(String? id) =>
    id == _devB ? ProductClass.supercapacitor : ProductClass.smartBattery;

List<String> _aliases(String id) =>
    id == _devNew ? const <String>[_devOld] : const <String>[];

HistoryRepo _repo(Database db, int pageSize) => HistoryRepo(db)
  ..idAliases = _aliases
  ..exportPageSize = pageSize;

Future<String> _export(HistoryRepo repo, _Case c, HistoryGranularity g) async {
  final r = await repo.exportCsv(
    since: c.since,
    until: c.until,
    deviceId: c.deviceId,
    labelFor: _label,
    classFor: _class,
    header: c.header
        ? <String>['OpenSmartBatt history', 'scope: ${c.name}']
        : const <String>[],
    granularity: g,
  );
  return r.text;
}

/// Compare [text] with the golden file [name] exactly, or write it in update
/// mode. On a mismatch the first differing line is reported, `\r` shown.
void _golden(String name, String text) {
  final file = File('$_dir/$name');
  if (_update) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(text);
    return;
  }
  expect(file.existsSync(), isTrue,
      reason: '$name missing — run with EXPORT_PAGING_GOLDEN_UPDATE=1 once');
  final want = file.readAsStringSync();
  if (text == want) return;
  final w = want.split('\n');
  final g = text.split('\n');
  for (var i = 0; i < w.length || i < g.length; i++) {
    final wl = i < w.length ? w[i] : '<end>';
    final gl = i < g.length ? g[i] : '<end>';
    expect(gl.replaceAll('\r', r'\r'), wl.replaceAll('\r', r'\r'),
        reason: '$name line ${i + 1} differs');
  }
  fail('$name differs from its golden');
}

/// The [Database] the export sees, recording every read it issues so the test
/// can ask SQLite how it would run each one. Only the two calls the export
/// makes are implemented; anything else fails loudly.
class _RecordingDb implements Database {
  _RecordingDb(this._inner);
  final Database _inner;
  final log = <(String, List<Object?>)>[];

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql,
      [List<Object?>? arguments]) {
    log.add((sql, arguments ?? const <Object?>[]));
    return _inner.rawQuery(sql, arguments);
  }

  /// Spelled out as the SQL sqflite would build, so the recorded text is the
  /// statement that actually runs.
  @override
  Future<List<Map<String, Object?>>> query(String table,
      {bool? distinct,
      List<String>? columns,
      String? where,
      List<Object?>? whereArgs,
      String? groupBy,
      String? having,
      String? orderBy,
      int? limit,
      int? offset}) {
    expect(distinct ?? false, isFalse);
    expect(columns, isNull);
    expect(groupBy, isNull);
    expect(having, isNull);
    final sql = StringBuffer('SELECT * FROM $table');
    if (where != null) sql.write(' WHERE $where');
    if (orderBy != null) sql.write(' ORDER BY $orderBy');
    if (limit != null) sql.write(' LIMIT $limit');
    if (offset != null) sql.write(' OFFSET $offset');
    return rawQuery(sql.toString(), whereArgs);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  setUpAll(sqfliteFfiInit);

  late AppDatabase appDb;
  setUp(() async {
    appDb = await AppDatabase.open(
        path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    await _seed(appDb.db);
  });
  tearDown(() => appDb.close());

  test('the fixture is the one the goldens were captured from', () async {
    final n = await appDb.db.rawQuery(
        'SELECT COUNT(*) AS n, MAX(id) AS m FROM ${Db.tableHistory}');
    // 7 unattributed + 6 former-id + 100 A + 10 A segments + 100 B + 34 new
    // + 20 demo + 2 out of order.
    expect(n.single['n'], 279);
    expect(n.single['m'], 279);
  });

  for (final g in HistoryGranularity.values) {
    group('${g.name}:', () {
      for (final c in _cases) {
        test('${c.name} — same bytes at every page size', () async {
          final name = '${c.name}_${g.name}.csv';
          if (_update) {
            _golden(name, await _export(_repo(appDb.db, 5000), c, g));
            return;
          }
          for (final size in _pageSizes) {
            final text = await _export(_repo(appDb.db, size), c, g);
            _golden(name, text);
          }
        });
      }
    });
  }

  // What the cursor buys, shown against SQLite's own plan for every query the
  // export issues (DATA-03). The bytes are pinned above; this pins the cost.
  //
  // Under LIMIT/OFFSET, page k made SQLite produce and discard k pages of rows
  // first, and the plans below were worse still on most scopes: every page
  // sorted (or grouped) the WHOLE scope in a temporary b-tree before skipping.
  // With the cursor, every page — the first included — is a range seek on a
  // timestamp index; a per-second page needs no sort at all, and a minute
  // page groups only the minutes it writes.
  group('every page starts at its cursor, not after skipping what was written',
      () {
    final rangeSeek = RegExp(
        r'^SEARCH history USING (COVERING )?INDEX idx_history_\w+ '
        r'\([^)]*timestamp[<>]\?');
    for (final g in HistoryGranularity.values) {
      for (final c in _cases) {
        test('${g.name} ${c.name}', () async {
          final rec = _RecordingDb(appDb.db);
          await _export(_repo(rec, 7), c, g);
          final pages = rec.log.where((q) => q.$1.contains('ORDER BY')).toList();
          expect(pages.length, greaterThan(2), reason: 'the fixture must page');
          for (final (sql, args) in pages) {
            // No page skips rows it has already written. (The minute edge
            // probe's OFFSET is the page size minus one, on every page.)
            final off = RegExp(r'OFFSET (\d+)').firstMatch(sql);
            if (off != null) {
              expect(int.parse(off.group(1)!), lessThan(7), reason: sql);
            }
            final plan =
                await appDb.db.rawQuery('EXPLAIN QUERY PLAN $sql', args);
            final detail = plan.map((r) => r['detail'] as String).toList();
            // ⚠️ The rebound unit's `device_id IN (…)` is the exception: two
            // ids cannot come out of one index already in timestamp order, so
            // SQLite sorts what is left below the cursor on every page. Rare
            // (only a unit that changed id), and no worse than before.
            if (c.name == 'rebound') continue;
            expect(detail.first, matches(rangeSeek), reason: '$sql\n$detail');
            final isGroupPage = sql.contains('GROUP BY');
            if (!isGroupPage) {
              expect(detail, isNot(contains('USE TEMP B-TREE FOR ORDER BY')),
                  reason: '$sql\n$detail');
            }
          }
        });
      }
    }
  });

  test('the file path writes the BOM, then the same bytes; progress ends at '
      'the total', () async {
    final dir = await Directory.systemTemp.createTemp('osb_paging');
    addTearDown(() => dir.delete(recursive: true));
    for (final g in HistoryGranularity.values) {
      for (final size in _pageSizes) {
        final file = File('${dir.path}/${g.name}_$size.csv');
        final calls = <(int, int)>[];
        final rows = await _repo(appDb.db, size).exportCsvToFile(
          file,
          labelFor: _label,
          classFor: _class,
          header: const <String>['OpenSmartBatt history', 'scope: all'],
          granularity: g,
          onProgress: (w, t) => calls.add((w, t)),
        );
        if (_update) continue;
        final want = File('$_dir/all_${g.name}.csv').readAsBytesSync();
        expect(file.readAsBytesSync(),
            <int>[...HistoryRepo.csvUtf8Bom, ...want],
            reason: '${g.name} at page size $size');
        // Progress: called after pages, never backwards, ends at the total,
        // and the total never moves.
        expect(calls, isNotEmpty);
        expect(calls.last, (rows, rows));
        expect(calls.map((c) => c.$2).toSet(), {rows});
        for (var i = 1; i < calls.length; i++) {
          expect(calls[i].$1, greaterThan(calls[i - 1].$1));
        }
        // And the preamble's `rows:` is that same number.
        final text = utf8.decode(want);
        expect(text, contains('# rows: $rows  '));
      }
    }
  });
}
