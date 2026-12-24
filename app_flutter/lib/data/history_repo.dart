/// OpenSmartBatt — telemetry history repository.
///
/// Persists [TelemetrySample] rows (mockup screen 4: History + CSV export).
/// Rows are written when `AppSettings.autoLog` is on (controller decides).
library;

import 'dart:io';

import 'package:csv/csv.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';

import '../demo/demo_device.dart';
import '../models/models.dart';
// FB-79. The one thing this layer knows about the MEANING of a stored byte:
// which `mode` codes are the two pack events. It was already known here —
// `queryListBuckets` picks `MAX(mode)` precisely because cut-off outranks
// anti-theft — but only as prose in a comment. Naming the constants makes that
// dependency single-sourced instead of a magic number waiting to drift, which
// is the exact failure the 0/2/4 → 0/1/2 correction was.
import '../protocol/selectors.dart' show ReportedStatus;
import 'app_database.dart';
import 'device_id_aliases.dart';

/// One time-bucket of averaged/min/max telemetry for the trend chart.
/// Produced DB-side by [HistoryRepo.queryBuckets] so large ranges never load
/// every row into Dart.
class HistoryBucket {
  const HistoryBucket({
    required this.at,
    this.avgPvlt,
    this.minPvlt,
    this.maxPvlt,
    this.avgTemp,
    this.minTemp,
    this.maxTemp,
    this.avgAmpere,
    this.minAmpere,
    this.maxAmpere,
    required this.count,
  });

  final DateTime at; // bucket start
  final double? avgPvlt, minPvlt, maxPvlt;
  final double? avgTemp, minTemp, maxTemp; // temperature averaged across bucket

  /// Pack current across the bucket — design 0085 S1 (FB-101).
  ///
  /// 🔴 [avgAmpere] is `samples`-WEIGHTED like its two twins, and current is the
  /// one quantity in the corpus where that is not a matter of a few percent:
  /// the measured `19:26` minute (405 / 69 / 3 / 56 samples) comes out at
  /// −0.68 A weighted and +1.80 A unweighted — DISCHARGING against CHARGING.
  /// See [HistoryRepo._wavg]; a bare `AVG(ampere)` here draws a line that is
  /// smooth, plausible and the wrong way round.
  ///
  /// [minAmpere]/[maxAmpere] stay unweighted for the same reason the pvlt and
  /// temperature extremes do: an extreme is a reading that HAPPENED. On current
  /// they carry a second meaning the other two do not have — the wire quantum
  /// is 1 A per count (`telemetry_decoder.current`, no division), so the SPREAD
  /// between them is literally "how many integer counts this minute jumped
  /// between", which is what the min–max band exists to show (design 0085 §3.3).
  final double? avgAmpere, minAmpere, maxAmpere;
  final int count;
}

/// How much detail an export asks for — design 0061 T4 (FB-71).
///
/// Storage granularity and EXPORT granularity are deliberately decoupled: the
/// table holds one row per second, and this decides what a file made out of it
/// looks like. That decoupling is the whole architectural point — a 7-day
/// export stays around 12 MB and can still be sent over LINE, while the seconds
/// remain on the phone for whoever needs them.
enum HistoryGranularity {
  /// One row per (unit, minute), values averaged — **the default**, and byte
  /// for byte what every export produced before FB-71.
  minute,

  /// Stored rows exactly as they are. Second rows come out as seconds; rows
  /// recorded before FB-71 come out as the minute averages they are, unchanged
  /// and unexpanded (design 0061 §3.2.3 E1). Skipping them would be silent data
  /// loss and expanding one into 60 identical seconds would be inventing
  /// measurements; the `bucket_s` column says which is which, per row.
  second;

  /// The machine-stable slug for the export preamble. ASCII, not localized —
  /// the reader is whoever receives the file.
  String get slug => this == HistoryGranularity.minute ? '1min' : '1s';
}

/// One history row on its way to storage — everything [HistoryRepo.insertSample]
/// takes as arguments, in a form a BATCH can carry.
///
/// It exists because the batch path could not otherwise be honest. The old
/// `insertSamples` took bare [TelemetrySample]s and wrote `samples` and
/// `app_build` as null for every row — the first is what the whole corpus
/// weights its per-minute statistics by, the second is how a row is dated to
/// the build that recorded it — and it carried none of the phone's own
/// speed / acceleration / G readings either. None of those omissions raises an
/// error; they just quietly produce rows that cannot be read properly months
/// later.
class HistoryWrite {
  const HistoryWrite({
    required this.sample,
    this.deviceId,
    this.samples,
    this.appBuild,
    this.speedMps,
    this.accelMps2,
    this.gLongMs2,
    this.gLatMs2,
    this.bucketS = 1,
  });

  final TelemetrySample sample;
  final String? deviceId;

  /// Telemetry snapshots folded into this row — see [HistoryRepo.insertSample].
  final int? samples;
  final String? appBuild;
  final double? speedMps, accelMps2, gLongMs2, gLatMs2;

  /// The window this row summarises, in seconds. Defaults to 1 because the
  /// batch path exists for the per-second writer; a caller writing anything
  /// else has to say so.
  final int bucketS;
}

/// One display bucket of the history LIST — design 0061 T3a/T3b.
///
/// The list stopped showing stored rows when storage went to one row per
/// second (design 0061 Phase 4): 60× the rows would have turned "the last
/// 1,000 records" from 16 hours into 16 minutes. It shows one entry per
/// display window instead, and this is that entry.
///
/// 🔴 **Why the extremes are carried and not just the mean.** A window is
/// classified normal / warning / event by the History screen, and the
/// thresholds are crossed by INSTANTS, not by averages: one second of
/// over-voltage inside a minute raises `maxPvlt` and leaves `avgPvlt` looking
/// perfectly ordinary. A list that classified on the mean would drop that
/// minute out of the "warnings only" filter — i.e. the 60× storage the user
/// paid for would buy a spike that the read path then averaged back out of
/// existence, with SQL that looks completely normal. So the screen judges on
/// [minPvlt] / [maxPvlt] / [maxTemp] and never on the means (design 0061
/// §3.3.2), and the means exist only to be DISPLAYED.
///
/// [sample] therefore carries the window's means for display; it is not a
/// reading anything ever reported, and its `timestamp` is the window's START.
class HistoryListRow {
  const HistoryListRow({
    required this.sample,
    required this.deviceId,
    required this.bucketMs,
    this.minPvlt,
    this.maxPvlt,
    this.minTemp,
    this.maxTemp,
    this.sawAntiTheft = false,
    this.sawCutOff = false,
    required this.rows,
    this.samples,
    this.minBucketS,
  });

  /// Window means for display, stamped with the window's start.
  final TelemetrySample sample;
  final String? deviceId;

  /// How wide the display window is. Not the stored `bucket_s` — one display
  /// window folds rows of any granularity.
  final int bucketMs;

  /// Extremes across the window. **The classification reads these.**
  final double? minPvlt, maxPvlt;
  final int? minTemp, maxTemp;

  /// Did EACH pack mode occur anywhere in this window (FB-79)?
  ///
  /// [sample]`.mode` is `MAX(mode)` and therefore names only ONE of them: a
  /// window holding both keeps the cut-off and loses the anti-theft. These
  /// flags are the un-collapsed answer, and the sub-line is their only reader —
  /// classification, the status badge and the "warnings only" filter all still
  /// go through `MAX(mode)` on purpose.
  ///
  /// Default false so a row built by hand (tests, and the chart's detail
  /// panel) means "nothing known", never "both happened".
  final bool sawAntiTheft, sawCutOff;

  /// Stored rows folded into this window (1 for a minute window over legacy
  /// data). Diagnostic; never shown as a sample count.
  final int rows;

  /// `SUM(samples)` — telemetry snapshots behind the window, null when no
  /// folded row counted any.
  final int? samples;

  /// `MIN(bucket_s)` over the folded rows — the FINEST granularity this window
  /// holds. Null means "not asked for" (a row built by hand, or by a query
  /// that does not select it), never "none".
  ///
  /// 🔑 It exists for exactly one question: **can this window be drilled into**
  /// (design 0074 §3.2). See [hasStoredSeconds].
  final int? minBucketS;

  /// Does this window hold at least one row finer than a minute?
  ///
  /// 🔴 **[rows] cannot answer this and must never be used to.** It is
  /// `COUNT(*)`, and a minute recorded before design 0061 Phase 4 is also
  /// several rows whenever a disconnect cut it into segments (design 0048 G2
  /// leaves those alone) — so `rows > 1` reads "there are seconds to show"
  /// on a minute that has none, and the drill-down would open on nothing.
  /// `MIN(bucket_s)` is the only column that answers it.
  ///
  /// Unknown ([minBucketS] null) counts as NO: a window that cannot say what
  /// it holds must not advertise a drill-down it may not be able to fill.
  bool get hasStoredSeconds => (minBucketS ?? 60) < 60;
}

/// Range-wide min/max/avg over RAW rows (not bucket-averaged), for the stats
/// strip. Nulls when the range has no data for that metric.
class HistoryStats {
  const HistoryStats({
    this.minPvlt,
    this.maxPvlt,
    this.avgPvlt,
    this.minTemp,
    this.maxTemp,
    this.avgTemp,
    this.minAmpere,
    this.maxAmpere,
    this.avgAmpere,
    this.firstAt,
    this.lastAt,
    required this.count,
  });

  final double? minPvlt, maxPvlt, avgPvlt;
  final double? minTemp, maxTemp, avgTemp;

  /// Range-wide current — 🔵 **design 0085 S4**, so the stats strip can follow
  /// the chart's left axis when it switches from voltage to current.
  ///
  /// 🔴 **[avgAmpere] is `samples`-WEIGHTED and the two means above it are
  /// NOT.** The inconsistency is deliberate, and it is written down here
  /// because nothing else on the read path would reveal it:
  ///
  ///  * Current is the ONE quantity the corpus has measured whose SIGN flips
  ///    between the weighted and the unweighted mean. The real 19:26 minute
  ///    (four rows, `samples` 405 / 69 / 3 / 56, amps −1.699 / +2.839 / +4.000
  ///    / +2.071) is **−0.68 A weighted — discharging** and **+1.80 A
  ///    unweighted — charging**. With a bare `AVG(ampere)` the strip would
  ///    print `+1.8A` directly underneath a chart line that [queryBuckets]
  ///    (which already uses [_wavg]) had drawn below zero. Two numbers, one
  ///    screen, opposite answers — design 0065 §6 R5's exact shape.
  ///  * `avgPvlt` / `avgTemp` stay on the bare `AVG` they have always used.
  ///    They are wrong in the same WAY — a segmented minute weighs its 3-sample
  ///    fragment like its 405-sample one — but not in the same DEGREE: there is
  ///    no sign to flip, and changing them would move numbers already on
  ///    users' screens. ⚠️ That is a SEPARATE decision, it has not been taken,
  ///    and design 0085 S4's scope is current only. Whoever takes it should
  ///    change all three together rather than leave a fourth mixture behind.
  final double? minAmpere, maxAmpere, avgAmpere;
  final DateTime? firstAt; // earliest row timestamp in range

  /// Newest row timestamp in range — 🔵 **design 0081 S1**.
  ///
  /// 🔑 It exists so the chart's bucket width can follow **the data's own
  /// span** instead of the range's. `firstAt` alone could not: the width was
  /// `(range cut-off → now)`, which for "today" grows all day whether or not
  /// anything was recorded. A unit that rode for 30 minutes at 15:00 had its
  /// 1,800 stored seconds drawn at a 5-minute bucket, because the divisor was
  /// the 15 hours since local midnight (design 0081 §1.1).
  ///
  /// Null exactly when [firstAt] is — i.e. when the range holds no rows.
  final DateTime? lastAt;
  final int count;

  static const empty = HistoryStats(count: 0);
}

/// CRUD + CSV export over the `history` table.
class HistoryRepo {
  HistoryRepo(this._db);

  final Database _db;

  /// Bumped after every delete from the history table — clear, retention
  /// prune, demo purge (2026-12-24 review, DEVHIST-03).
  ///
  /// A cheap way for a cache above this layer to know a result it holds may
  /// show rows that are gone: remember the value when the query started, and
  /// treat the result as stale once it differs. The data layer owns it so no
  /// caller of a delete has to remember to tell any cache, and so this file
  /// never has to know a cache exists.
  ///
  /// Process-wide (static) because the cache that reads it is. Two repos on
  /// two databases (tests) share it; that can only over-invalidate.
  static int get deletionGeneration => _deletionGeneration;
  static int _deletionGeneration = 0;

  /// Run [delete], then bump [deletionGeneration] whether or not it succeeded:
  /// a failed delete may still have removed rows.
  static Future<int> _deleting(Future<int> Function() delete) async {
    try {
      return await delete();
    } finally {
      _deletionGeneration++;
    }
  }

  /// design 0077 path A (FB-93) — see `device_id_aliases.dart`. Settable
  /// rather than constructor-injected so the composition root can wire it
  /// after the controller that answers it exists; null until then, and null
  /// means "no unit has ever been rebound", which is true of every install
  /// that has not.
  DeviceIdAliases? idAliases;

  /// Ordered CSV/column header. Matches [TelemetrySample.toMap] keys, with
  /// `timestamp` rendered as ISO-8601 in CSV (epoch-ms in the DB).
  ///
  /// STANDING RULE: new columns are appended AT THE END, never inserted, and
  /// existing columns never move or change meaning. Recipients already have
  /// spreadsheets built on the original column order; every column past `serial`
  /// was added later under this rule, and it is the only reason those
  /// spreadsheets still open. `device` is the HUMAN-readable identity (serial /
  /// alias / short hash) — never the raw `device_id` (a MAC address on Android).
  static const List<String> csvColumns = <String>[
    'timestamp',
    'pvlt',
    'svlt',
    'ampere',
    'temperature',
    'dvol1',
    'dvol2',
    'dvol3',
    'dvol4',
    'soh',
    'mode',
    'twf',
    'serial',
    'soc',
    'device',
    'samples',
    'app_build',
    // design 0042 / 0044, appended under the standing rule above.
    //
    // 🔑 These two describe the PHONE, not the unit named in this row's
    // `device` column. One phone, N connected units: every row of the same
    // minute carries the SAME speed, deliberately, so a per-device query must
    // not sum them. Minutes with nothing connected have no row at all rather
    // than a row with a speed and no device (design 0042 §3.9 (b)+(d); a
    // device-less history row is what design 0043 §3.1 refuses to write).
    //
    // Blank means one of: the feature is off, the signal was never live that
    // minute, or the build predates this column. The first is settled by the
    // `speed detection: on/off` preamble line, which is emitted unconditionally
    // for exactly that reason; the third by `app_build`.
    //
    'speed',
    'accel',
    // design 0045, appended when it started writing them — the note that used
    // to stand here reserved the place and said the columns must not appear
    // before the feature did.
    //
    // Same terms as `speed`/`accel` above: they describe the PHONE, and every
    // row of the same minute carries the same pair. Metres per second squared,
    // signed, in VEHICLE coordinates — `g_long` positive is accelerating and
    // negative is braking; `g_lat` positive is a LEFT-hand corner.
    //
    // ⚠️ Minute AVERAGES of a signed quantity. A minute spent accelerating and
    // braking averages towards zero, and so does a minute of alternating
    // corners; the number is honest about what it is (the mean of what the
    // rider was shown) rather than a peak nobody saw. Design 0045 §3.7 accepted
    // that when C1 settled the table's granularity.
    //
    // 🔑 `g_lat` is the only column in this table that can see CORNERING.
    // `accel` is the derivative of a GPS speed, which is a scalar along the
    // direction of travel — it cannot. That is the increment design 0045 Q4
    // wanted: "what did the current do through that bend" has no other source.
    //
    // Blank means the G meter was off, uncalibrated, or not on screen that
    // minute — settled by the `g meter: on/off` preamble line together with
    // `app_build`, exactly as `speed detection:` settles the two above.
    'g_long',
    'g_lat',
    // design 0061 T4d (FB-71), appended under the standing rule above. HOW WIDE
    // THE WINDOW THIS ROW SUMMARISES IS, in seconds: 60 for every row recorded
    // before FB-71 and for any row a per-minute export aggregated, 1 for a
    // stored second exported as itself.
    //
    // 🔴 It is the row's GRANULARITY, never its duration and never its
    // confidence. A minute cut into segments by a disconnect can hold as few as
    // 3 samples and is still `bucket_s = 60`; `samples` is the only column that
    // says how much data is behind the row.
    //
    // Per row rather than per file because ONE FILE HOLDS BOTH. An export asked
    // for at second resolution over a range reaching back before FB-71 contains
    // stored seconds and legacy minute averages side by side, and the
    // preamble's `resolution: contains=` says so — but only this column says
    // WHICH ROWS.
    'bucket_s',
  ];

  /// Insert one telemetry sample, attributed to [deviceId] when known.
  ///
  /// [samples] is how many telemetry snapshots this row averaged. It is NOT
  /// part of [TelemetrySample]: the device never reports it, it is an artefact
  /// of our own per-minute aggregation, and mixing the two would blur where a
  /// number came from. Null means "unknown" — never 0, which would claim the
  /// row averaged nothing.
  ///
  /// [appBuild] is the build that RECORDED the row — not the one that exports
  /// it. This table accumulates across upgrades, so the two can differ by
  /// months, and an export that only names the exporting build cannot say which
  /// version produced any particular row.
  /// [speedMps] / [accelMps2] / [gLongMs2] / [gLatMs2] are the PHONE's, not
  /// this unit's — same "artefact
  /// of our own aggregation, not part of [TelemetrySample]" reasoning as
  /// [samples] and [appBuild], and for a sharper reason: the device never
  /// reports them and never could. Folding them onto the sample type would put
  /// a phone reading inside the object whose entire job is to say what a
  /// battery said. Null means the minute had no live GPS sample (or the feature
  /// is off) — never 0.0, which would claim the phone was measured standing
  /// still.
  ///
  /// **One row per (device, minute)** (design 0048). The controller flushes a
  /// partial minute whenever the app may lose control of its own execution, so
  /// one minute can arrive here in several segments; each extra segment used to
  /// become another row with the same timestamp, and the history screen —
  /// which renders `HH:mm:ss`, and every segment carries `:00` — showed them as
  /// identical duplicates. Segments are merged instead: the numbers combine by
  /// sample-count weight, which for a mean is exact (a weighted mean of the
  /// segments IS the mean of the whole minute), so the merge loses nothing.
  ///
  /// "This minute was cut into N segments" is diagnostic, not user data, and
  /// the diagnostic log already records it in full (`app paused` / `app hidden`
  /// / `link: disconnected`). It was never on this screen: `samples` appears
  /// only in the CSV.
  ///
  /// Rows written by earlier builds are NOT rewritten (design 0048 G2,
  /// 2026-08-07 ruling). Past minutes may still hold several rows; only one of
  /// them — the newest — is ever merged into, and the others are left alone.
  ///
  /// ⚠️ The read-modify-write runs in a TRANSACTION, and it has to. Design 0048
  /// §3 argued it was already safe because writes go through [PendingWrites] —
  /// but that class states plainly that it is "not a queue and not a
  /// scheduler", it only tracks futures that are *already running*. Two flushes
  /// of the same minute can therefore overlap, both see no existing row, and
  /// both insert.
  Future<int> insertSample(
    TelemetrySample sample, {
    String? deviceId,
    int? samples,
    String? appBuild,
    double? speedMps,
    double? accelMps2,
    double? gLongMs2,
    double? gLatMs2,
    int bucketS = 60,
  }) {
    final incoming = _row(sample, deviceId, samples, appBuild,
        speedMps: speedMps,
        accelMps2: accelMps2,
        gLongMs2: gLongMs2,
        gLatMs2: gLatMs2,
        bucketS: bucketS);

    return _db.transaction<int>((txn) async {
      // `device_id IS NULL` rather than `= ?`: unattributed rows are their own
      // bucket, and SQL equality never matches NULL.
      final existing = await txn.query(
        Db.tableHistory,
        columns: null,
        where: deviceId == null
            ? 'timestamp = ? AND device_id IS NULL'
            : 'timestamp = ? AND device_id = ?',
        whereArgs: deviceId == null
            ? [incoming['timestamp']]
            : [incoming['timestamp'], deviceId],
        orderBy: 'id DESC',
        limit: 1,
      );
      if (existing.isEmpty) {
        return txn.insert(Db.tableHistory, incoming);
      }
      final old = existing.first;
      final id = (old['id'] as num).toInt();
      await txn.update(
        Db.tableHistory,
        _mergeRows(old, incoming),
        where: 'id = ?',
        whereArgs: [id],
      );
      return id;
    });
  }

  /// Columns holding a per-minute MEAN, so two segments of one minute combine
  /// by sample-count weight. Everything else is last-value-wins, which is what
  /// an uninterrupted minute would have produced anyway: the controller takes
  /// non-averaged fields from the minute's last sample.
  static const List<String> _meanColumns = <String>[
    'pvlt',
    'svlt',
    'ampere',
    'speed',
    'accel',
    'g_long',
    'g_lat',
  ];

  /// Same, but stored as INTEGER — so the weighted mean is rounded back.
  static const List<String> _meanIntColumns = <String>['temperature'];

  /// Combine an incoming segment into the row already stored for that minute.
  ///
  /// A null on either side is not a zero: it contributes no weight, and the
  /// other side's value survives unchanged. `samples` is null only when NEITHER
  /// side counted — never 0, which would claim the row averaged nothing.
  static Map<String, Object?> _mergeRows(
    Map<String, Object?> old,
    Map<String, Object?> incoming,
  ) {
    final oldN = (old['samples'] as num?)?.toInt();
    final incN = (incoming['samples'] as num?)?.toInt();
    // An unknown or non-positive count still has to weigh something, or a
    // segment that forgot to count would silently erase one that did.
    final wOld = (oldN != null && oldN > 0) ? oldN : 1;
    final wInc = (incN != null && incN > 0) ? incN : 1;

    final merged = <String, Object?>{};
    for (final entry in incoming.entries) {
      final col = entry.key;
      final inc = entry.value;
      final prev = old[col];

      if (col == 'samples') {
        merged[col] =
            (oldN == null && incN == null) ? null : (oldN ?? 0) + (incN ?? 0);
        continue;
      }

      final isMean = _meanColumns.contains(col);
      final isMeanInt = _meanIntColumns.contains(col);
      if (!isMean && !isMeanInt) {
        merged[col] = inc ?? prev;
        continue;
      }

      final a = (prev as num?)?.toDouble();
      final b = (inc as num?)?.toDouble();
      final double? value;
      if (a == null) {
        value = b;
      } else if (b == null) {
        value = a;
      } else {
        value = (a * wOld + b * wInc) / (wOld + wInc);
      }
      merged[col] = value == null ? null : (isMeanInt ? value.round() : value);
    }
    return merged;
  }

  /// Write many rows in ONE transaction — design 0061 T7a/T7d, the path the
  /// per-second recorder uses.
  ///
  /// 🔴 **Why this exists at all.** [insertSample] opens a transaction and does
  /// a read-modify-write per row. At one row per minute per unit that is one
  /// transaction a minute; at one per SECOND it is sixty, and this project has
  /// already run one accidental experiment in writing a row per sample — the
  /// class comment on the controller's bucket records a **900× write
  /// amplification with no error, no exception and nothing on screen**. Sixty
  /// platform round-trips a minute is not that, but it is the same direction,
  /// so writes are accumulated for ~10 seconds and committed together: six
  /// round-trips a minute against the one we have today.
  ///
  /// 🔑 **Segments of the same second are merged HERE, in memory, before the
  /// batch** — same weighting [_mergeRows] uses, which for a mean is exact. A
  /// second can still arrive in pieces (a lifecycle flush can land mid-second),
  /// and design 0048's guarantee is one row per (device, window). Merging in
  /// Dart keeps that guarantee without a single DB read.
  ///
  /// ⚠️ **The guarantee is per BATCH, not absolute.** If two segments of one
  /// second land in different batches — a flush falling exactly on the boundary
  /// — they become two rows, exactly as segmented minutes have since design
  /// 0048 G2. That is why every read path aggregates rather than assuming one
  /// row per window.
  Future<void> insertSamples(Iterable<HistoryWrite> writes) async {
    // Insertion order preserved: rows go in the order they were recorded, so a
    // reader of `id` sees the sequence that actually happened.
    final merged = <String, Map<String, Object?>>{};
    final order = <String>[];
    for (final w in writes) {
      final row = _row(w.sample, w.deviceId, w.samples, w.appBuild,
          speedMps: w.speedMps,
          accelMps2: w.accelMps2,
          gLongMs2: w.gLongMs2,
          gLatMs2: w.gLatMs2,
          bucketS: w.bucketS);
      // The same key [insertSample] merges on — exact timestamp plus device.
      // NUL cannot occur in a device id, so the two halves cannot run
      // together into a colliding key.
      //
      // 🔴 Spelled as the six-character ESCAPE below, never as a literal NUL
      // byte. A raw NUL here compiles, passes every test, and `git diff` still
      // renders the file — but `grep` classifies the WHOLE FILE as binary and
      // skips it. This project's standing rule is "grep -rn for every landing
      // point before you change anything" (`docs/feedback-triage/discipline.md`,
      // 2026-08-14), so a source file invisible to grep is one whose next change
      // gets made with a call site unseen. Found exactly that way on 2026-08-14:
      // a repo-wide grep for `bucketExpr` came back empty while the symbol was
      // sitting a few hundred lines below this one.
      final key = '${w.deviceId ?? ''}\u0000${row['timestamp']}';
      final prev = merged[key];
      if (prev == null) {
        merged[key] = row;
        order.add(key);
      } else {
        merged[key] = _mergeRows(prev, row);
      }
    }
    if (merged.isEmpty) return;
    final batch = _db.batch();
    for (final k in order) {
      batch.insert(Db.tableHistory, merged[k]!);
    }
    await batch.commit(noResult: true);
  }

  static Map<String, Object?> _row(
    TelemetrySample s,
    String? deviceId,
    int? samples,
    String? appBuild, {
    double? speedMps,
    double? accelMps2,
    double? gLongMs2,
    double? gLatMs2,
    int bucketS = 60,
  }) =>
      Map<String, Object?>.from(s.toMap())
        ..['device_id'] = deviceId
        ..['samples'] = samples
        ..['app_build'] = appBuild
        ..['speed'] = speedMps
        ..['accel'] = accelMps2
        ..['g_long'] = gLongMs2
        ..['g_lat'] = gLatMs2
        // 🔴 Written explicitly, never left to the column's DEFAULT. The
        // default is 60 (it is what back-filled every v16 row on upgrade), so
        // an insert that omitted this would silently claim a stored second was
        // a minute average — and nothing downstream could tell.
        ..['bucket_s'] = bucketS;

  /// Query history newest-first.
  ///
  /// - [since]: only rows with `timestamp >= since`.
  /// - [limit]: cap row count (most recent kept).
  Future<List<TelemetrySample>> querySamples({
    DateTime? since,
    int? limit,
    String? deviceId,
    bool attributedOnly = false,
  }) async {
    final (where, args) =
        _scope(since: since, deviceId: deviceId, attributedOnly: attributedOnly);
    final rows = await _db.query(
      Db.tableHistory,
      where: where,
      whereArgs: args,
      orderBy: 'timestamp DESC, id DESC',
      limit: limit,
    );
    return rows.map(TelemetrySample.fromMap).toList(growable: false);
  }

  /// Same as [querySamples], but each row keeps the device it was recorded
  /// against.
  ///
  /// [TelemetrySample] deliberately carries no device id (it models what the
  /// DEVICE reported, not our attribution of it), yet the History screen has to
  /// know a row's product class to decide whether a reading is meaningful — a
  /// super-capacitor streams a current register that is permanently pinned at
  /// 0.0 A, so that zero is a placeholder, not a measurement. The CSV
  /// exporter already solves this by reading the raw row; this gives the UI the
  /// same footing instead of tempting anyone to widen the model.
  Future<List<({TelemetrySample sample, String? deviceId})>>
      querySamplesWithDevice({
    DateTime? since,
    int? limit,
    String? deviceId,
    bool attributedOnly = false,
  }) async {
    final (where, args) =
        _scope(since: since, deviceId: deviceId, attributedOnly: attributedOnly);
    final rows = await _db.query(
      Db.tableHistory,
      where: where,
      whereArgs: args,
      orderBy: 'timestamp DESC, id DESC',
      limit: limit,
    );
    return rows
        .map((m) => (
              sample: TelemetrySample.fromMap(m),
              deviceId: m['device_id'] as String?,
            ))
        .toList(growable: false);
  }

  /// WHERE clause for a time/device scope. A null [deviceId] means "every
  /// device" — it never matches only the NULL (unattributed) rows.
  ///
  /// [attributedOnly] additionally drops the rows that carry NO device at all
  /// (design 0043 §3.2). It is OPT-IN rather than the default for one reason:
  /// the export must keep emitting those rows, and it is the only way anyone
  /// can still reach them once the History screen stops showing them. An
  /// opt-out default would put that guarantee one forgotten argument away,
  /// whereas an opt-in one cannot leak into a call site that never asks for it.
  ///
  /// [until] is the other end, and it is **half-open**: `timestamp < until`,
  /// where [since] is inclusive (design 0074 §3.1, T1). One minute's window is
  /// therefore `[t, t+60s)` and the row written at `14:04:00.000` belongs to
  /// 14:04 in every reader — the drill-down, the list it drills into, and the
  /// export all cut the boundary in the same place. A closed upper bound would
  /// put that one row in BOTH minutes, and nothing would raise an error; the
  /// second would simply appear twice, in two different windows.
  (String?, List<Object?>?) _scope({
    DateTime? since,
    DateTime? until,
    String? deviceId,
    bool attributedOnly = false,
  }) {
    final clauses = <String>[];
    final args = <Object?>[];
    // Redundant when [deviceId] is set (`NULL = 'AA'` is NULL, never true), but
    // spelled out anyway so the clause reads the same in every scope and a
    // reader never has to re-derive SQL's three-valued logic to be sure.
    if (attributedOnly) clauses.add('device_id IS NOT NULL');
    if (since != null) {
      clauses.add('timestamp >= ?');
      args.add(since.millisecondsSinceEpoch);
    }
    if (until != null) {
      clauses.add('timestamp < ?');
      args.add(until.millisecondsSinceEpoch);
    }
    if (deviceId != null) {
      // design 0077 path A (FB-93): a rebound record's older rows are still
      // keyed by the id that was dialled when they were written, so scoping to
      // the CURRENT id alone would empty the history page of a unit that
      // changed NSUUID. Nothing was moved; the query widened instead.
      //
      // 🔑 One id stays `= ?`, not a one-element `IN`. Not for speed — SQLite
      // plans them the same — but so that every existing test, log line and
      // EXPLAIN of an un-rebound unit reads exactly as it did before. The new
      // shape appears only where a rebind actually happened.
      final ids = scopeIdsFor(deviceId, idAliases);
      if (ids.length == 1) {
        clauses.add('device_id = ?');
      } else {
        clauses.add('device_id IN (${List.filled(ids.length, '?').join(',')})');
      }
      args.addAll(ids);
    }
    if (clauses.isEmpty) return (null, null);
    return (clauses.join(' AND '), args);
  }

  /// The bucket-start expression, in SQL, for [bucketMs]-wide windows aligned
  /// to LOCAL midnight — design 0061 T13 (Q6, ruled 2026-08-14).
  ///
  /// `timestamp` is a UTC epoch, so the previous `(timestamp / b) * b` cut its
  /// buckets on UTC boundaries: at UTC+8 a 24-hour bucket ran 08:00 to 08:00
  /// and the chart labelled it `MM/dd` — so 08/01 08:00 .. 08/02 08:00 was
  /// drawn as "08/01". Shifting by the offset before dividing and back after
  /// puts the boundary on the viewer's own midnight.
  ///
  /// 🔴 **The offset is the VIEWER's, taken when the query runs**
  /// ([DateTime.now].timeZoneOffset), not the writer's, not a setting, not the
  /// unit's RTC. The chart answers "which day did I, here, now, see this on",
  /// and that is a question about the person looking.
  ///
  /// 🔴 **The same data viewed from two time zones therefore buckets
  /// DIFFERENTLY, and that is the intended behaviour, not a defect.** Written
  /// down because the obvious "fixes" — pinning a zone, or storing the
  /// recording zone — each invert the paragraph above. Whoever comes to
  /// "correct" this should have to argue with this comment first.
  ///
  /// ⚠️ Callers must use the SAME string in `SELECT` and in `GROUP BY`.
  /// Two expressions that merely agree mathematically are one edit away from
  /// grouping by one key and reporting another — and SQLite would not complain;
  /// the chart would simply draw its points in the wrong places.
  static String bucketExpr(int bucketMs, int tzOffsetMs) =>
      '(((timestamp + ($tzOffsetMs)) / $bucketMs) * $bucketMs - ($tzOffsetMs))';

  /// Local-zone offset at the moment of the query — see [bucketExpr].
  static int currentTzOffsetMs() =>
      DateTime.now().timeZoneOffset.inMilliseconds;

  /// SQL for the `samples`-WEIGHTED mean of [col].
  ///
  /// 🔴 A bare `AVG(col)` is wrong here and the corpus has measured how wrong.
  /// One stored minute can be several rows (design 0048 G2 leaves old segments
  /// alone), and those segments hold wildly different sample counts —
  /// `conventions.md` records a 19:26 minute stored as 405 / 69 / 3 / 56, where
  /// the unweighted mean of the four `ampere` values comes out with THE WRONG
  /// SIGN, and a 20:09 minute off by 69 %. The standing corpus rule is
  /// "per-minute statistics are always weighted by `samples`", and a new
  /// aggregation that ignored it would re-introduce, in the app, the exact
  /// defect four separate log batches have re-discovered.
  ///
  /// Rows with a NULL [col] contribute no weight, so a segment that never read
  /// the register cannot dilute one that did — the same rule [_mergeRows]
  /// follows. A NULL or non-positive `samples` still weighs 1, or a segment
  /// that forgot to count would erase one that did.
  static String _wavg(String col) =>
      'SUM(CASE WHEN $col IS NULL THEN 0.0 '
      'ELSE $col * 1.0 * (CASE WHEN COALESCE(samples, 0) > 0 THEN samples ELSE 1 END) END) / '
      'NULLIF(SUM(CASE WHEN $col IS NULL THEN 0 '
      'ELSE (CASE WHEN COALESCE(samples, 0) > 0 THEN samples ELSE 1 END) END), 0)';

  /// The History LIST, aggregated into [bucketMs]-wide display windows,
  /// newest-first — design 0061 T3a.
  ///
  /// Grouped by (device, window), never by window alone: the screen scopes
  /// itself to one unit today, but a query that would silently average a 3.7 V
  /// power bank into a 14 V capacitor if it ever stopped doing so is not one to
  /// leave lying around (FB-38's shape).
  ///
  /// [limit] caps WINDOWS, not stored rows — and it no longer saves any I/O
  /// (see [HistoryListRow] and the History screen's `_rowCap`): SQLite must
  /// scan and group every row matching the scope before it can know which
  /// windows are the newest. That is what makes `idx_history_device_ts`
  /// (schema v17) load-bearing rather than a nicety.
  ///
  /// [tzOffsetMs] defaults to the viewer's current offset; it is a parameter so
  /// a test can pin it. See [bucketExpr] for why it exists at all.
  Future<List<HistoryListRow>> queryListBuckets({
    DateTime? since,
    DateTime? until,
    required int bucketMs,
    int? limit,
    String? deviceId,
    bool attributedOnly = false,
    int? tzOffsetMs,
  }) async {
    final b = bucketMs < 1000 ? 1000 : bucketMs;
    final off = tzOffsetMs ?? currentTzOffsetMs();
    final bucket = bucketExpr(b, off);
    final (clause, scopeArgs) = _scope(
        since: since,
        until: until,
        deviceId: deviceId,
        attributedOnly: attributedOnly);
    final where = clause == null ? '' : 'WHERE $clause';
    final rows = await _db.rawQuery(
      // ⚠️ `$bucket` appears in SELECT and in GROUP BY as the SAME string —
      // see [bucketExpr].
      'SELECT $bucket AS bucket, device_id AS device_id, '
      '${_wavg('pvlt')} AS avgPvlt, MIN(pvlt) AS minPvlt, MAX(pvlt) AS maxPvlt, '
      '${_wavg('svlt')} AS avgSvlt, '
      '${_wavg('ampere')} AS avgAmpere, '
      '${_wavg('temperature')} AS avgTemp, '
      'MIN(temperature) AS minTemp, MAX(temperature) AS maxTemp, '
      // Discrete, so "did it happen in this window", never an average. MAX over
      // the ReportedStatus space orders it the way the screen reads it:
      // cut-off (2) outranks anti-theft (1) outranks normal (0), which is the
      // same precedence `_classify` applies to a single row.
      'MAX(mode) AS mode, '
      // FB-79. `MAX(mode)` answers "the most serious mode in this window" and
      // that is the right thing for the badge — but it is a LOSSY answer, and
      // the direction it loses in matters: a minute holding both modes keeps
      // the cut-off and drops the anti-theft entirely. Anti-theft is the one
      // that trips LATER, on a current spike, so a moving vehicle is the case
      // where "it also went into anti-theft" is worth more than the label it
      // was collapsed into (`docs/devices/common.md`, 斷電 vs 防盜). These two
      // flags are what lets the sub-line say both happened; nothing else reads
      // them, and `mode` above is deliberately left alone so classification,
      // filtering and the badge do not move.
      //
      // CASE WHEN, not `MAX(mode = 1)`. `mode` is nullable and `NULL = 1` is
      // NULL, so the naive form answers NULL — not 0 — for a window whose rows
      // all have an unknown mode. ⚠️ Measured: swapping the two forms changes
      // NOTHING today, because the Dart side below coalesces null to false, and
      // the null-mode test stays green either way. So this is not a defect
      // being avoided; it is the SQL answering correctly on its own instead of
      // leaning on a `??` two hundred lines away.
      'MAX(CASE WHEN mode = ${ReportedStatus.antiTheftActive} THEN 1 ELSE 0 END)'
      ' AS sawAntiTheft, '
      'MAX(CASE WHEN mode = ${ReportedStatus.cutOffActive} THEN 1 ELSE 0 END)'
      ' AS sawCutOff, '
      // The WORST health bucket seen, for the same reason the thresholds use
      // extremes: a window that dipped is a window that dipped.
      'MIN(soh) AS soh, '
      // design 0074 §3.2: the FINEST granularity folded into this window, and
      // the only honest answer to "is there anything to drill into". MIN, not
      // MAX: the upgrade minute holds one legacy row and a handful of seconds,
      // and it does have seconds to show.
      'MIN(bucket_s) AS minBucketS, '
      'SUM(samples) AS samples, COUNT(*) AS n '
      'FROM ${Db.tableHistory} $where '
      'GROUP BY device_id, $bucket '
      'ORDER BY bucket DESC${limit == null ? '' : ' LIMIT $limit'}',
      <Object?>[...?scopeArgs],
    );
    double? d(Object? v) => (v as num?)?.toDouble();
    int? i(Object? v) => (v as num?)?.toInt();
    return rows
        .map((r) => HistoryListRow(
              sample: TelemetrySample(
                timestamp: DateTime.fromMillisecondsSinceEpoch(
                    (r['bucket'] as num).toInt()),
                pvlt: d(r['avgPvlt']),
                svlt: d(r['avgSvlt']),
                current: d(r['avgAmpere']),
                temperatureC: d(r['avgTemp'])?.round(),
                mode: i(r['mode']),
                sohBucket: i(r['soh']),
              ),
              deviceId: r['device_id'] as String?,
              bucketMs: b,
              minPvlt: d(r['minPvlt']),
              maxPvlt: d(r['maxPvlt']),
              minTemp: i(r['minTemp']),
              maxTemp: i(r['maxTemp']),
              sawAntiTheft: (i(r['sawAntiTheft']) ?? 0) != 0,
              sawCutOff: (i(r['sawCutOff']) ?? 0) != 0,
              rows: i(r['n']) ?? 0,
              samples: i(r['samples']),
              minBucketS: i(r['minBucketS']),
            ))
        .toList(growable: false);
  }

  /// The seconds inside ONE list window — the History list's drill-down
  /// (design 0074 §3.1).
  ///
  /// 🔑 **It is [queryListBuckets] with the window narrowed to a second, and
  /// that is the whole point.** The obvious implementation — read the stored
  /// rows of that minute back exactly as they are — is wrong twice:
  ///
  ///  * a second can be stored as MORE THAN ONE row. [insertSamples] merges
  ///    segments of one second in memory, but its own comment says the
  ///    guarantee is per BATCH, not absolute — a flush landing on a batch
  ///    boundary leaves two rows for one second, and reading them raw would put
  ///    `14:03:07` on screen twice;
  ///  * it would fold them with a second set of arithmetic. The list's numbers
  ///    come from [_wavg] (`samples`-weighted, and the corpus has measured four
  ///    times how wrong a bare `AVG` is here); a drill-down that averaged its
  ///    own way would let the row and the seconds inside it disagree about the
  ///    same minute — which is FB-74's defect exactly, except this time both
  ///    numbers would be on screen at once.
  ///
  /// So the seconds are display windows too, 1,000 ms wide, produced by the
  /// same query with the same weighting, the same `MAX(mode)` precedence and
  /// the same MIN/MAX extremes. Each returned row's own [HistoryListRow.rows]
  /// says how many stored rows that second folded, and its
  /// [HistoryListRow.minBucketS] whether it is a real second or the legacy
  /// minute average sitting at `:00` (design 0074 §3.2).
  ///
  /// [from] is the window start (inclusive) and [windowMs] its width; the range
  /// is HALF-OPEN — see [_scope].
  ///
  /// ⚠️ **Pass [deviceId].** The query groups by (device, second), so calling
  /// it unscoped over a minute two units were both recording returns two rows
  /// per second with nothing on them to say which unit each belongs to.
  ///
  /// Newest-first, the same direction as the list it opens from. A minute reads
  /// chronologically the other way round, and if that turns out to matter this
  /// is where to reverse it — but having the inner list run one way and the
  /// outer the other is a worse first guess than matching.
  Future<List<HistoryListRow>> querySecondsInWindow({
    required DateTime from,
    int windowMs = 60000,
    String? deviceId,
    bool attributedOnly = false,
    int? tzOffsetMs,
  }) =>
      queryListBuckets(
        since: from,
        until: from.add(Duration(milliseconds: windowMs)),
        bucketMs: 1000,
        deviceId: deviceId,
        attributedOnly: attributedOnly,
        tzOffsetMs: tzOffsetMs,
      );

  /// Bucketed trend for the chart: groups rows into [bucketMs]-wide buckets and
  /// returns avg/min/max of pvlt + temperature + ampere per bucket (ascending
  /// by time). Current joined the other two in design 0085 S1 (FB-101).
  /// [bucketMs] >= 60000 (one minute, the storage granularity).
  /// FB-38: [deviceId] scopes the chart the same way it scopes the list. These
  /// two used to build their own `WHERE` instead of going through [_scope],
  /// which is exactly how the device dimension came to exist on the list and
  /// not on the chart — so the History screen drew one unit's 3.7 V beside
  /// another's 14 V and called it a voltage anomaly.
  ///
  /// Buckets are aligned to the VIEWER's local midnight — see [bucketExpr] for
  /// the offset's provenance and for why the same data buckets differently in
  /// another time zone on purpose. [tzOffsetMs] is a parameter only so a test
  /// can pin it.
  ///
  /// 🔴 **FB-74: the means here are `samples`-WEIGHTED, and the extremes are
  /// not decoration.** This query used to spell both averages as a bare
  /// `AVG(col)` — the exact construction [_wavg] exists to forbid, and the one
  /// the corpus has measured wrong four times (a stored minute is several rows
  /// with wildly different `samples` counts, see [_wavg]). The list had already
  /// been fixed by design 0061 T3a; leaving the chart unweighted meant the line
  /// and the row under it could report different numbers for the same minute,
  /// with nothing on screen to say which was right.
  ///
  /// [HistoryBucket.minPvlt]/[HistoryBucket.maxPvlt] and their temperature
  /// twins are what makes an INSTANT survive the read path. A second at 15.5 V
  /// inside a one-hour bucket moves the mean by about four millivolts; the mean
  /// is the right thing to DRAW as a trend and the wrong thing to look at when
  /// asking "did this unit ever go over voltage". The chart is required to put
  /// the extremes on screen — axis window and min–max band both (FB-74) — and
  /// `history_chart_aggregation_test.dart` pins it.
  Future<List<HistoryBucket>> queryBuckets({
    DateTime? since,
    DateTime? until,
    required int bucketMs,
    String? deviceId,
    bool attributedOnly = false,
    int? tzOffsetMs,
  }) async {
    final b = bucketMs < 60000 ? 60000 : bucketMs;
    final off = tzOffsetMs ?? currentTzOffsetMs();
    final bucket = bucketExpr(b, off);
    // 🔵 **`until` added by design 0081 S3** — the landscape chart plots a
    // WINDOW the user has panned to, so it needs an upper bound. `_scope` has
    // supported one since design 0074 (`queryListBuckets` passes it); this
    // query simply never asked. Half-open, like every other range here.
    final (clause, scopeArgs) = _scope(
        since: since,
        until: until,
        deviceId: deviceId,
        attributedOnly: attributedOnly);
    final where = clause == null ? '' : 'WHERE $clause';
    final args = <Object?>[...?scopeArgs];
    final rows = await _db.rawQuery(
      // ⚠️ `$bucket` is the same string in SELECT and GROUP BY, deliberately —
      // see [bucketExpr]. The two used to be spelled differently here
      // (`(timestamp / b) * b` against `timestamp / b`); they agreed, but only
      // by arithmetic, and a divergence would have grouped by one key while
      // reporting another with no error anywhere.
      // ⚠️ `${_wavg(...)}`, never a bare `AVG` — see the doc comment above and
      // [_wavg] itself. MIN/MAX stay unweighted on purpose: an extreme is a
      // reading that HAPPENED, and weighting it by how many snapshots the row
      // folded would be meaningless.
      'SELECT $bucket AS bucket, '
      '${_wavg('pvlt')} AS avgPvlt, MIN(pvlt) AS minPvlt, MAX(pvlt) AS maxPvlt, '
      '${_wavg('temperature')} AS avgTemp, MIN(temperature) AS minTemp, '
      'MAX(temperature) AS maxTemp, '
      // 🔵 design 0085 S1 (FB-101). Current was already stored, already on the
      // list row, already in the seconds drill-down and already column 4 of the
      // CSV — the chart was the one outlet that could not see it.
      // 🔴 `${_wavg('ampere')}`, never `AVG(ampere)`: of the three quantities
      // aggregated here, current is the only one the corpus has measured
      // changing SIGN under an unweighted mean (see [HistoryBucket.avgAmpere]).
      // MIN/MAX unweighted, exactly as above.
      '${_wavg('ampere')} AS avgAmpere, MIN(ampere) AS minAmpere, '
      'MAX(ampere) AS maxAmpere, COUNT(*) AS n '
      'FROM ${Db.tableHistory} $where '
      'GROUP BY $bucket ORDER BY bucket ASC',
      args,
    );
    double? d(Object? v) => (v as num?)?.toDouble();
    return rows
        .map((r) => HistoryBucket(
              at: DateTime.fromMillisecondsSinceEpoch((r['bucket'] as num).toInt()),
              avgPvlt: d(r['avgPvlt']),
              minPvlt: d(r['minPvlt']),
              maxPvlt: d(r['maxPvlt']),
              avgTemp: d(r['avgTemp']),
              minTemp: d(r['minTemp']),
              maxTemp: d(r['maxTemp']),
              avgAmpere: d(r['avgAmpere']),
              minAmpere: d(r['minAmpere']),
              maxAmpere: d(r['maxAmpere']),
              count: (r['n'] as num?)?.toInt() ?? 0,
            ))
        .toList(growable: false);
  }

  /// Range-wide min/max/avg over raw rows (accurate stats, not bucket-averaged).
  /// FB-38: see [queryBuckets] — same gap, same fix.
  ///
  /// 🔵 **[until] added by design 0083 S1** — the last of the four read paths
  /// to get an upper bound, and the one where its absence was hardest to see.
  /// Since design 0081 S1 the chart derives its BUCKET WIDTH from
  /// [HistoryStats.firstAt] / [lastAt] (`historyChartBucketMs`), so a `lastAt`
  /// reaching past the selected range would divide the span by a number that
  /// covers rows the chart is not drawing: every plotted point would average
  /// MORE time than it should. Nothing throws and no row is wrong — the chart
  /// simply comes out coarser, which reads as a rendering choice rather than a
  /// missing WHERE clause. Half-open, like every other range here; see
  /// [_scope].
  Future<HistoryStats> aggregate({
    DateTime? since,
    DateTime? until,
    String? deviceId,
    bool attributedOnly = false,
  }) async {
    final (clause, scopeArgs) = _scope(
        since: since,
        until: until,
        deviceId: deviceId,
        attributedOnly: attributedOnly);
    final where = clause == null ? '' : 'WHERE $clause';
    final args = <Object?>[...?scopeArgs];
    final r = await _db.rawQuery(
      'SELECT MIN(pvlt) AS minP, MAX(pvlt) AS maxP, AVG(pvlt) AS avgP, '
      'MIN(temperature) AS minT, MAX(temperature) AS maxT, AVG(temperature) AS avgT, '
      // 🔴 design 0085 S4 — `${_wavg('ampere')}`, and a bare `AVG(ampere)`
      // here is the one mistake in this query that changes an ANSWER rather
      // than a digit: see [HistoryStats.minAmpere] for the measured minute
      // where the two disagree about whether the battery was charging.
      // MIN/MAX stay unweighted, the same rule pvlt and temperature follow —
      // an extreme is a reading that happened, not an average of anything.
      'MIN(ampere) AS minA, MAX(ampere) AS maxA, '
      '${_wavg('ampere')} AS avgA, '
      // 🔵 `MAX(timestamp)` added by design 0081 S1 — see [HistoryStats.lastAt]
      // for why the chart cannot derive its bucket width without it.
      'MIN(timestamp) AS firstTs, MAX(timestamp) AS lastTs, '
      'COUNT(*) AS n FROM ${Db.tableHistory} $where',
      args,
    );
    final row = r.first;
    double? d(Object? v) => (v as num?)?.toDouble();
    final firstTs = (row['firstTs'] as num?)?.toInt();
    final lastTs = (row['lastTs'] as num?)?.toInt();
    return HistoryStats(
      minPvlt: d(row['minP']),
      maxPvlt: d(row['maxP']),
      avgPvlt: d(row['avgP']),
      minTemp: d(row['minT']),
      maxTemp: d(row['maxT']),
      avgTemp: d(row['avgT']),
      minAmpere: d(row['minA']),
      maxAmpere: d(row['maxA']),
      avgAmpere: d(row['avgA']),
      firstAt:
          firstTs == null ? null : DateTime.fromMillisecondsSinceEpoch(firstTs),
      lastAt:
          lastTs == null ? null : DateTime.fromMillisecondsSinceEpoch(lastTs),
      count: (row['n'] as num?)?.toInt() ?? 0,
    );
  }

  /// Total stored sample count, unattributed rows included.
  Future<int> count() async {
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM ${Db.tableHistory}',
    );
    return (r.first['n'] as num?)?.toInt() ?? 0;
  }

  /// Rows that carry a device — i.e. everything the History screen can show.
  ///
  /// This is the number the screen's footer reports (design 0043 §3.2), and it
  /// is also one half of the invariant that licensed removing the screen's
  /// "all devices" option: it must equal the sum of [deviceGroups]' counts.
  /// If it ever exceeds that sum, some showable row belongs to no group and is
  /// therefore reachable from nowhere on the screen — the footer would then
  /// disagree with the lists above it, in public, which is the point of putting
  /// this number there rather than [count].
  Future<int> countAttributed() async {
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM ${Db.tableHistory} WHERE device_id IS NOT NULL',
    );
    return (r.first['n'] as num?)?.toInt() ?? 0;
  }

  /// One entry per device that history actually holds rows for.
  ///
  /// This — not `saved_devices` — is what the History screen's device picker
  /// offers (design 0043 §3.4). The two disagree in both directions: deleting a
  /// saved record leaves its rows behind, and saving a record is a MANUAL step
  /// the user can cancel, so a unit can accumulate a month of history without
  /// ever appearing in the saved list. Sourcing the picker from `saved_devices`
  /// therefore produced options that were guaranteed empty alongside data that
  /// was unreachable; grouping history against itself makes the picker and the
  /// data agree by construction.
  ///
  /// Deliberately NOT time-scoped. The picker answers "which units does this
  /// database know about", which is a different question from "which stretch of
  /// time am I looking at" — a list that shrank with the range would make units
  /// blink out when the user switched to "today" and read as data loss.
  ///
  /// [lastAt] is the newest row for that device, used to order the units that
  /// have no saved record left to sort by, and to tell two ids for the same
  /// physical unit apart after an iOS reinstall rotates its NSUUID.
  Future<List<({String deviceId, int count, DateTime lastAt})>>
      deviceGroups() async {
    final rows = await _db.rawQuery(
      'SELECT device_id AS id, COUNT(*) AS n, MAX(timestamp) AS lastAt '
      'FROM ${Db.tableHistory} WHERE device_id IS NOT NULL '
      'GROUP BY device_id',
    );
    return rows
        .map((r) => (
              deviceId: r['id'] as String,
              count: (r['n'] as num?)?.toInt() ?? 0,
              lastAt: DateTime.fromMillisecondsSinceEpoch(
                  (r['lastAt'] as num?)?.toInt() ?? 0),
            ))
        .toList(growable: false);
  }

  /// Delete all history rows.
  Future<int> clearHistory() =>
      _deleting(() => _db.delete(Db.tableHistory));

  /// The one predicate behind [deleteOlderThan] and [countOlderThan].
  ///
  /// Shared so the number the retention confirmation shows is, by
  /// construction, the number the prune then removes — Owner ruling
  /// 2026-12-24 (review Q9). Two copies of `timestamp < ?` would agree today
  /// and drift the first time one of them learnt about another tier.
  static const String _olderThanWhere = 'timestamp < ?';

  /// Delete rows older than [before]; returns rows removed.
  Future<int> deleteOlderThan(DateTime before) {
    return _deleting(() => _db.delete(
          Db.tableHistory,
          where: _olderThanWhere,
          whereArgs: [before.millisecondsSinceEpoch],
        ));
  }

  /// How many rows [deleteOlderThan] would remove for the same [before].
  Future<int> countOlderThan(DateTime before) async {
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM ${Db.tableHistory} WHERE $_olderThanWhere',
      [before.millisecondsSinceEpoch],
    );
    return (r.first['n'] as num?)?.toInt() ?? 0;
  }

  /// Write matching rows (newest-first) into [file] as CSV with header.
  ///
  /// `timestamp` is emitted as ISO-8601; remaining columns are the raw values
  /// (empty cell for nulls). The finished file is what goes to `share_plus`.
  ///
  /// [labelFor] turns a stored `device_id` into the human-readable identity for
  /// the `device` column — never the raw id, which is a MAC address on Android
  /// and would leak into every shared file. Rows recorded before the schema had
  /// a device column have no device id, so they get an empty cell rather than a
  /// guess.
  /// [classFor] resolves a stored `device_id` to its product class. It exists
  /// for one reason: a super-capacitor streams the 0x2E current register pinned
  /// at exactly 0.0 A even though it cannot measure current. The dashboard hides
  /// that readout for the same reason, so exporting `0.0` would tell the
  /// recipient the unit is drawing no current — a claim the device never made.
  /// Those cells get this exporter's empty value instead (the same `null` the
  /// dvol columns already use). Rows with no device id keep whatever was
  /// recorded: we do not know their class, so we do not edit their data.
  ///
  /// [header] lines are emitted first, each prefixed with `# `, followed by a
  /// repo-computed `rows / range / devices` summary line and then the column
  /// header. Together they let a recipient answer "where did this come from and
  /// is any of it missing?" from the file alone. The split of duties is
  /// deliberate: the caller knows the PROVENANCE (app build, platform, which
  /// scope the user picked) and only it can reach `PackageInfo`; this repo knows
  /// the CONTENT and can count it DB-side, without a result set to walk.
  ///
  /// Returns the number of DATA rows written. Callers must test `rows == 0` for
  /// "nothing to export" — with a preamble present the file is never empty, so
  /// the old `!csv.contains('\n')` check would always pass.
  ///
  /// 🔑 **No `limit` parameter, deliberately** (design 0030 T4c, FB-59). The
  /// History screen used to pass its own `_rowCap = 1000` — the list's UI paging
  /// bound — straight into the export, so an export of a longer range was
  /// SILENTLY truncated to its newest 1,000 rows and nothing in the file or on
  /// the screen said so. The cap is a property of a scrolling list, never of a
  /// file; the export's bound is the time range the user picked and nothing
  /// else. It is absent rather than defaulted to null so that no call site can
  /// reintroduce one by passing a variable that happens to be in scope.
  ///
  /// 📄 **Paged and streamed** (design 0030 T4b). Rows are fetched
  /// [_exportPageSize] at a time (per minute: the whole minutes holding that
  /// many stored rows) and appended to [file] as they are converted,
  /// so the peak memory cost is one page — not the whole export, which used to
  /// exist THREE times over at once (`List<Map>` → `List<List>` → one `String`).
  /// The event loop is yielded between pages, so BLE notifications keep being
  /// delivered and the keep-alive write cannot time out mid-export (FB-40's
  /// neighbourhood).
  /// [granularity] decides what a ROW of this file is (design 0061 T4d):
  /// [HistoryGranularity.minute] aggregates stored rows into one row per
  /// (unit, minute) — which is byte for byte what every export produced before
  /// FB-71 — while [HistoryGranularity.second] emits stored rows untouched.
  /// Either way every row states its own `bucket_s`.
  Future<int> exportCsvToFile(
    File file, {
    DateTime? since,
    DateTime? until,
    String? deviceId,
    String Function(String? deviceId)? labelFor,
    ProductClass Function(String? deviceId)? classFor,
    List<String> header = const [],
    HistoryGranularity granularity = HistoryGranularity.minute,
    void Function(int written, int total)? onProgress,
  }) async {
    final sink = file.openWrite();
    try {
      // A UTF-8 byte-order mark first, and only in the FILE. Without it Excel
      // reads the CSV in the system's legacy code page and every non-ASCII
      // cell — the `device` label (`機車黑盒子`), a user's own unit name —
      // turns to mojibake, while the bytes themselves are correct UTF-8
      // (owner report 2026-11-24). The in-memory [exportCsv] stays BOM-free:
      // it is text, not a file a spreadsheet opens.
      sink.add(csvUtf8Bom);
      return await _exportCsvStream(
        granularity: granularity,
        // Flushing per page is what keeps the streaming honest: an unawaited
        // `IOSink.write` only queues, so without this the whole export would
        // pile up in the sink's buffer and we would have moved the peak rather
        // than removed it.
        emit: (chunk) async {
          sink.write(chunk);
          await sink.flush();
        },
        since: since,
        until: until,
        deviceId: deviceId,
        labelFor: labelFor,
        classFor: classFor,
        header: header,
        onProgress: onProgress,
      );
    } finally {
      await sink.flush();
      await sink.close();
    }
  }

  /// In-memory variant of [exportCsvToFile], for tests and callers that already
  /// hold the whole thing (there are none in the app — every export path writes
  /// a file). Same bytes after the file's leading UTF-8 BOM
  /// ([csvUtf8Bom]), same row count; it just accumulates them in a
  /// [StringBuffer] instead of a sink, so it carries the memory cost the file
  /// path exists to avoid. Do not reach for it from the UI.
  Future<({String text, int rows})> exportCsv({
    DateTime? since,
    DateTime? until,
    String? deviceId,
    String Function(String? deviceId)? labelFor,
    ProductClass Function(String? deviceId)? classFor,
    List<String> header = const [],
    HistoryGranularity granularity = HistoryGranularity.minute,
  }) async {
    final buf = StringBuffer();
    final rows = await _exportCsvStream(
      granularity: granularity,
      emit: (chunk) async => buf.write(chunk),
      since: since,
      until: until,
      deviceId: deviceId,
      labelFor: labelFor,
      classFor: classFor,
      header: header,
    );
    return (text: buf.toString(), rows: rows);
  }

  /// The UTF-8 byte-order mark [exportCsvToFile] writes before the preamble,
  /// so spreadsheet apps (Excel above all) decode the file as UTF-8.
  static const List<int> csvUtf8Bom = [0xEF, 0xBB, 0xBF];

  /// Rows fetched (and converted, and written) per page — design 0030 T4b.
  static const int _exportPageSize = 5000;

  /// The page size the export actually uses: [_exportPageSize], unless a test
  /// shrinks it so that paging can be exercised without inserting thousands of
  /// rows (`export_paging_equivalence_test.dart`).
  @visibleForTesting
  int exportPageSize = _exportPageSize;

  /// The row separator the CSV body uses. Spelled out and handed to the
  /// converter rather than left to its default, because the streamed writer has
  /// to emit it itself between pages: if the two ever disagreed, every 5,000th
  /// row would join the one before it.
  static const String _csvEol = '\r\n';
  static const ListToCsvConverter _csv = ListToCsvConverter(eol: _csvEol);

  /// The paged core behind [exportCsvToFile] / [exportCsv].
  ///
  /// The preamble has to be written BEFORE any row, yet its `rows: / range: /
  /// devices: / builds:` summary describes all of them. It is therefore
  /// computed with aggregate SQL (see [_contentSummarySql]) over the same scope
  /// the pages walk — no result set is held to derive it.
  ///
  /// 🔑 That summary is only trustworthy if the scope cannot move underneath
  /// the paging, and it can: this app writes a history row every minute while
  /// the export runs. `LIMIT/OFFSET` over a newest-first order shifted by one
  /// for every row inserted mid-export, which duplicated a row at each page
  /// boundary; the cursor paging that replaced it (DATA-03) cannot repeat a
  /// row, but a row inserted below the cursor would still be written and a
  /// count taken up front would then disagree with what was
  /// written. So the whole export is pinned to the rows that existed when it
  /// started, by id — every later row sorts above the pin and is simply not
  /// part of this file. `rows:` then equals the number of rows written, by
  /// construction rather than by luck.
  ///
  /// 📐 **Two shapes of page** (design 0061 T4d). At
  /// [HistoryGranularity.second] a page is stored rows, exactly as before. At
  /// [HistoryGranularity.minute] a page is `GROUP BY (device, minute)` over a
  /// run of whole minutes, and the count applies to GROUPS — `rows:` still
  /// equals the rows written, but they are windows now.
  Future<int> _exportCsvStream({
    required Future<void> Function(String chunk) emit,
    DateTime? since,
    DateTime? until,
    String? deviceId,
    String Function(String? deviceId)? labelFor,
    ProductClass Function(String? deviceId)? classFor,
    List<String> header = const [],
    HistoryGranularity granularity = HistoryGranularity.minute,
    int? tzOffsetMs,
    void Function(int written, int total)? onProgress,
  }) async {
    // No `attributedOnly` here, and there must never be one: since design 0043
    // the History screen hides rows with no device, so this export is the only
    // remaining way to get them off the phone. Those rows were never deleted
    // precisely because this path keeps them reachable — a CSV names the device
    // on every row, so one file holding several units cannot mislead the way a
    // single averaged chart line does.
    //
    // 🔵 **[until] added by design 0083 S4.** Half-open, like every other range
    // here. ⚠️ It composes with the id PIN below rather than replacing it: the
    // pin freezes WHICH rows exist, the bound says which of them are in scope.
    // A bounded export of a past window is unaffected by the pin, and an export
    // whose upper end is "now" still needs it.
    final (scopeClause, scopeArgs) =
        _scope(since: since, until: until, deviceId: deviceId);
    final pin = await _maxRowId();
    // design 0097 §2.3 ①: a demo unit's rows never leave the phone in a file.
    final where = scopeClause == null
        ? 'id <= ? AND $kNotDemoRowSql'
        : '$scopeClause AND id <= ? AND $kNotDemoRowSql';
    final args = <Object?>[...?scopeArgs, pin];
    final byMinute = granularity == HistoryGranularity.minute;
    // Aligned to the viewer's local minute, the same expression the list and
    // the chart group by — see [bucketExpr]. A whole-hour offset cannot move a
    // minute boundary, but there are zones offset by 30 and 45 minutes, and
    // having the export cut its minutes somewhere the screen does not is
    // exactly the "the file and the screen say different things" failure this
    // whole change is trying not to commit.
    final bucket = bucketExpr(60000, tzOffsetMs ?? currentTzOffsetMs());
    final groupBy = 'device_id, $bucket';

    final total =
        byMinute ? await _countGroups(where, args, groupBy) : await _countWhere(where, args);
    // A per-device export cannot state its own completeness from the result set
    // — the rows it excluded are, by definition, not in it. So count them
    // separately. `_contentSummary` can say "(+unattributed)" only for an
    // all-devices export, which is exactly the asymmetry that let per-device
    // CSVs look complete while dropping 11.3 % of their samples.
    final excluded = deviceId == null
        ? 0
        : await countUnattributed(since: since, until: until);
    // The other half of the same silent loss: rows attributed to a DIFFERENT
    // unit are dropped by [_scope] and were reported nowhere. See
    // [countOtherDevices].
    final fromOthers = deviceId == null
        ? 0
        : await countOtherDevices(deviceId, since: since, until: until);

    final preamble = <String>[
      for (final h in header) '# $h',
      if (header.isNotEmpty)
        '# ${await _contentSummarySql(where, args, rows: total, bucket: byMinute ? bucket : null)}',
      // Omitted entirely at zero: an empty field reads as a missing feature
      // (export_header.dart's rule).
      if (header.isNotEmpty && excluded > 0)
        '# excluded: $excluded unattributed rows',
      if (header.isNotEmpty && fromOthers > 0)
        '# excluded: $fromOthers rows from other devices',
    ];
    // The column header closes the preamble block. There is no `# truncated:`
    // line to go with it and there cannot be one any more: with the row cap
    // gone (T4c) this path has no way to stop early, so a line reporting
    // truncation would be unreachable code claiming to guard against something
    // that can no longer happen.
    await emit([...preamble, ''].join('\n'));
    await emit(_csv.convert(<List<Object?>>[csvColumns]));

    // 🔑 Keyset paging (2026-12-24 review, DATA-03). Each page starts where
    // the previous one ended instead of at `OFFSET written`: SQLite produced
    // and discarded every row before an OFFSET, so page k cost k pages and a
    // whole export was quadratic — and a per-minute page re-grouped the whole
    // scope just to throw most of it away. The bytes written are unchanged
    // (`export_paging_equivalence_test.dart`); only where each page starts is.
    final pageSize = exportPageSize;
    var written = 0;
    // The first page's cursor: above every row. Bounding the first page like
    // all the others keeps SQLite on the same index walk, instead of sorting
    // the whole scope once to find its newest page.
    const open = 0x7FFFFFFFFFFFFFFF;
    // Per second: the last row written, `(timestamp, id)` — the full sort
    // key, so ties on `timestamp` cannot be skipped or repeated.
    var afterTs = open;
    var afterId = open;
    // Per minute: pages are runs of WHOLE minutes, and this is the (exclusive)
    // minute the next run ends at; null before the first.
    int? beforeBucket;
    var exhausted = false;
    while (written < total && !exhausted) {
      final List<Map<String, Object?>> page;
      if (byMinute) {
        // A minute cannot be split across pages — its row is an aggregate of
        // all of it — so a page is not "the next N groups" but "the minutes
        // holding the next N stored rows". The edge is the minute of the
        // N-th newest row still to go; the page is every minute from there
        // up to the previous edge.
        //
        // The `timestamp` bounds are implied by the `$bucket` ones (a bucket
        // starts less than one minute from every row in it) and exist only so
        // SQLite can range-scan an index rather than group the whole scope;
        // the `$bucket` bounds decide.
        const minuteMs = 60000;
        final upper = beforeBucket == null
            ? ' AND timestamp < ?'
            : ' AND timestamp < ? AND $bucket < ?';
        final upperArgs = <Object?>[
          if (beforeBucket == null) open,
          if (beforeBucket != null) ...[beforeBucket + minuteMs, beforeBucket],
        ];
        final edge = await _db.rawQuery(
          'SELECT $bucket AS b FROM ${Db.tableHistory} '
          'WHERE $where$upper '
          'ORDER BY timestamp DESC LIMIT 1 OFFSET ${pageSize - 1}',
          [...args, ...upperArgs],
        );
        final low = edge.isEmpty ? null : (edge.first['b'] as num).toInt();
        // The last run (no edge) still gets a lower bound, below every row,
        // for the same reason as [open]: with a range at only one end SQLite
        // may walk the table by id instead.
        final lower = low == null
            ? ' AND timestamp > ?'
            : ' AND timestamp > ? AND $bucket >= ?';
        final lowerArgs = <Object?>[
          if (low == null) -open,
          if (low != null) ...[low - minuteMs, low],
        ];
        page = await _db.rawQuery(
          'SELECT $bucket AS timestamp, device_id AS device_id, '
          '${_minuteExportColumns()} '
          'FROM ${Db.tableHistory} WHERE $where$upper$lower '
          'GROUP BY $groupBy '
          'ORDER BY timestamp DESC, device_id DESC',
          [...args, ...upperArgs, ...lowerArgs],
        );
        // Fewer than N rows were left, so this page took all of them.
        if (low == null) exhausted = true;
        beforeBucket = low;
      } else {
        // `timestamp <= ?` repeats half of the OR so the index can seek to
        // the cursor; the OR alone would make SQLite walk every row already
        // written to find it — the cost this replaces.
        page = await _db.query(
          Db.tableHistory,
          where: '$where AND timestamp <= ? AND (timestamp < ? OR id < ?)',
          whereArgs: <Object?>[...args, afterTs, afterTs, afterId],
          orderBy: 'timestamp DESC, id DESC',
          limit: pageSize,
        );
        if (page.length < pageSize) exhausted = true;
        if (page.isNotEmpty) {
          afterTs = (page.last['timestamp'] as num).toInt();
          afterId = (page.last['id'] as num).toInt();
        }
      }
      // Rows deleted under us: a per-second page that comes back empty has
      // nothing after it, and an empty run of minutes is skipped — the edge
      // still moved, so this cannot spin.
      if (page.isEmpty) continue;
      final rows = <List<Object?>>[];
      for (final m in page) {
        final id = m['device_id'] as String?;
        final isCapacitor =
            id != null && classFor?.call(id) == ProductClass.supercapacitor;
        rows.add(<Object?>[
          // Read straight off the row rather than through
          // `TelemetrySample.fromMap`: only the timestamp is taken from the
          // model, and building a whole sample object per row to reach one
          // field costs an allocation the streaming exists to avoid. Same
          // conversion, epoch-ms to local ISO-8601.
          DateTime.fromMillisecondsSinceEpoch((m['timestamp'] as num?)?.toInt() ?? 0)
              .toIso8601String(),
          for (final c in csvColumns.skip(1))
            if (c == 'device')
              // A demo id is printed raw for the reason `LogRepo._sectionLabel`
              // gives (design 0097); a real one only ever through [labelFor].
              (id == null
                  ? null
                  : isDemoDeviceId(id)
                      ? id
                      : labelFor?.call(id))
            else if (c == 'ampere' && isCapacitor)
              null // see [classFor]: the device cannot measure current
            else
              m[c],
        ]);
      }
      await emit(_csvEol + _csv.convert(rows));
      written += page.length;
      onProgress?.call(written, total);
      // Design 0030 T4b: hand the event loop back between pages. `convert()` is
      // synchronous and does not, so without this a large export is one
      // uninterrupted block of work with BLE notifications queued behind it.
      await Future<void>.delayed(Duration.zero);
    }
    return written;
  }

  /// The aggregate `SELECT` list for a per-minute export page — design 0061
  /// T4d. Every CSV column except `timestamp` and `device_id`, which the caller
  /// supplies as the group keys.
  ///
  /// 🔑 **The means are weighted by `samples`, exactly as the History list is**
  /// (see [_wavg] for the measured reason, and for why a bare `AVG` over
  /// segmented minute rows can come out with the wrong SIGN). Screen and file
  /// agreeing about the same minute is not a nicety here: the reporter reads
  /// one and we read the other.
  ///
  /// ⚠️ **The non-mean columns report the LARGEST value in the window, not the
  /// last one.** [_mergeRows] — the app's one rule for combining rows of the
  /// same minute — calls them last-value-wins, and a `GROUP BY` on the SQLite
  /// this app is allowed to assume cannot express "last" (window functions need
  /// 3.25+, and on Android sqflite runs against the system library on a minSdk
  /// 24 device). The choice is therefore between the largest and an arbitrary
  /// one; the largest at least reproduces, and for the two that matter it fails
  /// in the safe direction — `mode` keeps a cut-off rather than a normal, and
  /// `twf` keeps a fault word rather than a zero. `soh` is the exception and
  /// takes MIN, matching the list: a window that dipped is a window that
  /// dipped.
  static String _minuteExportColumns() {
    const means = <String>[
      'pvlt',
      'svlt',
      'ampere',
      'dvol1',
      'dvol2',
      'dvol3',
      'dvol4',
      'speed',
      'accel',
      'g_long',
      'g_lat',
    ];
    // Stored INTEGER, so the weighted mean is rounded back — same treatment
    // `_mergeRows` gives them.
    const meanInts = <String>['temperature', 'soc'];
    return <String>[
      for (final c in means) '${_wavg(c)} AS $c',
      for (final c in meanInts) 'CAST(ROUND(${_wavg(c)}) AS INTEGER) AS $c',
      'MIN(soh) AS soh',
      'MAX(mode) AS mode',
      'MAX(twf) AS twf',
      'MAX(serial) AS serial',
      'MAX(app_build) AS app_build',
      'SUM(samples) AS samples',
      // 🔴 A literal, and correct by construction: this row IS a minute window,
      // whatever the rows underneath it were. A minute window built out of
      // stored seconds is `60` for the same reason one built out of a legacy
      // minute average is — `bucket_s` describes the row in the file, not its
      // ancestry.
      '60 AS bucket_s',
    ].join(', ');
  }

  /// Rows a per-minute export of this scope would write — i.e. how many
  /// (unit, minute) windows it holds.
  Future<int> _countGroups(
      String where, List<Object?> args, String groupBy) async {
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM '
      '(SELECT 1 FROM ${Db.tableHistory} WHERE $where GROUP BY $groupBy)',
      args,
    );
    return (r.first['n'] as num?)?.toInt() ?? 0;
  }

  /// How many rows an export of this scope at [granularity] would write.
  ///
  /// Used by the export sheet's size estimate (design 0061 T4c / Q4), where it
  /// must run OFF the UI thread's critical path — at second resolution this
  /// counts a table 60× the size of the one that used to be here.
  ///
  /// 🔵 [until] added by design 0083 S4, and it must move WITH the export: an
  /// estimate computed over a wider scope than the file is not a rounding
  /// error, it is a different question. The sheet shows it before the user
  /// commits, so an unbounded estimate under a bounded export would overstate
  /// exactly when the user is deciding whether to proceed.
  Future<int> countExportRows({
    DateTime? since,
    DateTime? until,
    String? deviceId,
    required HistoryGranularity granularity,
    int? tzOffsetMs,
  }) async {
    final (clause, scopeArgs) =
        _scope(since: since, until: until, deviceId: deviceId);
    final where = clause ?? '1';
    final args = <Object?>[...?scopeArgs];
    if (granularity == HistoryGranularity.second) {
      return _countWhere(where, args);
    }
    final bucket = bucketExpr(60000, tzOffsetMs ?? currentTzOffsetMs());
    return _countGroups(where, args, 'device_id, $bucket');
  }

  /// The distinct stored granularities in this scope, ascending — the raw
  /// material for the preamble's `resolution: contains=` line (design 0061
  /// §3.2.3). Empty when the scope holds no rows at all, which is a DIFFERENT
  /// statement from "one granularity" and is why the caller must not default
  /// it.
  /// 🔵 [until] added by design 0083 S4 — **not listed in §3.4's table, and
  /// added on the same argument as the two counts there.** This feeds the
  /// preamble's `resolution: contains=` line, which states what the EXPORTED
  /// scope holds; left unbounded it would announce a granularity that appears
  /// only outside the window, and a reader checking the file against that line
  /// would find it absent.
  Future<List<int>> distinctBucketWidths({
    DateTime? since,
    DateTime? until,
    String? deviceId,
  }) async {
    final (clause, scopeArgs) =
        _scope(since: since, until: until, deviceId: deviceId);
    // design 0097 review: describes what an export CONTAINS, and an export
    // never contains demo rows (see [_exportCsvStream]).
    final where = clause == null
        ? 'WHERE $kNotDemoRowSql'
        : 'WHERE $clause AND $kNotDemoRowSql';
    final rows = await _db.rawQuery(
      'SELECT DISTINCT bucket_s AS b FROM ${Db.tableHistory} $where '
      'ORDER BY b ASC',
      <Object?>[...?scopeArgs],
    );
    return rows
        .map((r) => (r['b'] as num?)?.toInt())
        .whereType<int>()
        .toList(growable: false);
  }

  /// Highest `id` currently in the table, used to pin an export's scope. Zero on
  /// an empty table — `id <= 0` then matches nothing, which is correct.
  Future<int> _maxRowId() async {
    final r = await _db.rawQuery('SELECT MAX(id) AS m FROM ${Db.tableHistory}');
    return (r.first['m'] as num?)?.toInt() ?? 0;
  }

  Future<int> _countWhere(String where, List<Object?> args) async {
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM ${Db.tableHistory} WHERE $where',
      args,
    );
    return (r.first['n'] as num?)?.toInt() ?? 0;
  }

  /// Rows in range that carry no device attribution, and are therefore absent
  /// from every per-device export. Counted directly rather than inferred from
  /// the result set, which cannot see them.
  /// Rows recorded before the unit was identified, in [since]'s range.
  ///
  /// Used by the EXPORT header only. The History screen used to call this too,
  /// to footnote how many rows its device scope was hiding; design 0043 §3.6.1
  /// withdrew that note. A row with no device is not a category the user has to
  /// understand — it is a record that should never have been written (§3.1 now
  /// prevents it), so the screen simply does not deal in it. The export still
  /// declares the count because a file that cannot state what it omits is the
  /// original problem this whole line of work exists to fix.
  ///
  /// 🔵 [until] added by design 0083 S4. 🔴 **A header line that counted rows
  /// outside the exported window would describe omissions the file was never
  /// going to contain** — the reader would see "12,400 rows recorded before the
  /// unit was identified" against a two-day export whose window holds none of
  /// them, and could not tell which number was wrong. Half-open, matching
  /// [_scope]; the clause is spelled out here rather than delegated because
  /// this query's `device_id IS NULL` predicate is the opposite of `_scope`'s.
  Future<int> countUnattributed({DateTime? since, DateTime? until}) async {
    final where = <String>['device_id IS NULL'];
    final args = <Object?>[];
    if (since != null) {
      where.add('timestamp >= ?');
      args.add(since.millisecondsSinceEpoch);
    }
    if (until != null) {
      where.add('timestamp < ?');
      args.add(until.millisecondsSinceEpoch);
    }
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM ${Db.tableHistory} WHERE ${where.join(' AND ')}',
      args,
    );
    return (r.first['n'] as num?)?.toInt() ?? 0;
  }

  /// Delete demo rows (design 0097 §2.3 ②): every demo unit's at startup, or
  /// just [deviceId]'s when that demo link ends — so ending demo A cannot wipe
  /// the seed demo B has just written. Returns the number of rows removed.
  Future<int> purgeDemoRows({String? deviceId}) {
    if (deviceId == null) {
      return _deleting(
          () => _db.delete(Db.tableHistory, where: kDemoRowSql));
    }
    if (!isDemoDeviceId(deviceId)) {
      throw ArgumentError.value(deviceId, 'deviceId', 'not a demo unit');
    }
    return _deleting(() => _db.delete(Db.tableHistory,
        where: 'device_id = ?', whereArgs: <Object?>[deviceId]));
  }

  /// Rows in range belonging to some OTHER unit than [deviceId] — the other
  /// half of the same silent loss [countUnattributed] covers.
  ///
  /// The first pass at export completeness counted the rows with NO device and
  /// stopped there, but [_scope] filters `device_id = ?`, which drops rows
  /// belonging to a DIFFERENT unit just as completely — and unlike the
  /// unattributed ones, those said nothing at all. A phone that has watched two
  /// packs exports one of them and the CSV reads as though the other had never
  /// been connected.
  ///
  /// Reported separately from [countUnattributed], never summed: "recorded
  /// before we knew the unit" and "belongs to a different unit" are different
  /// facts, and only the first is a shortcoming of ours.
  ///
  /// Scoped by [since] and [until] — unlike the log's equivalent, which has no
  /// time window.
  /// A count that reached outside the exported range would describe rows the
  /// file was never going to contain, which is not the question the header
  /// line answers.
  ///
  /// `IS NOT NULL` is redundant under SQL three-valued logic (`NULL != 'AA'`
  /// evaluates to NULL, not true, so unattributed rows never match), but it is
  /// spelled out so the partition against [countUnattributed] is exact and
  /// visibly so: every excluded row lands in exactly one of the two.
  ///
  /// "This unit" is every id [_scope] exports it under (design 0077 path A).
  /// Compared with the current id alone, a rebound unit's older rows — which
  /// are in the file — were reported as rows from other devices.
  Future<int> countOtherDevices(String deviceId,
      {DateTime? since, DateTime? until}) async {
    final ids = scopeIdsFor(deviceId, idAliases);
    final where = <String>[
      'device_id IS NOT NULL',
      for (final _ in ids) 'device_id != ?',
      // A demo unit's rows are not "from another device" — the export never
      // carries them (design 0097), so they must not be reported as dropped.
      kNotDemoRowSql,
    ];
    final args = <Object?>[...ids];
    if (since != null) {
      where.add('timestamp >= ?');
      args.add(since.millisecondsSinceEpoch);
    }
    // 🔵 design 0083 S4 — see [countUnattributed] for why both counts have to
    // move with the export's window rather than only with its lower end.
    if (until != null) {
      where.add('timestamp < ?');
      args.add(until.millisecondsSinceEpoch);
    }
    final r = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM ${Db.tableHistory} WHERE ${where.join(' AND ')}',
      args,
    );
    return (r.first['n'] as num?)?.toInt() ?? 0;
  }

  /// `rows: N  range: A .. B  devices: N` — what the file actually contains, so
  /// a recipient can see the size and span of the data instead of guessing.
  ///
  /// Computed DB-side over the export's pinned scope, because the preamble is
  /// written before the first page is fetched and no result set exists yet to
  /// summarise (design 0030 T4b). The wording, spacing and omission rules are
  /// unchanged from the version that walked the rows — recipients have
  /// spreadsheets and scripts reading these lines.
  ///
  /// [rows] is passed in rather than counted here, because at per-minute
  /// granularity the file's rows are WINDOWS and `COUNT(*)` over the table
  /// would describe something the reader is not holding. [bucket] is the same
  /// aggregation's bucket expression, non-null in that case only, so `range:`
  /// names the first and last row IN THE FILE instead of landing up to 59
  /// seconds away from them.
  Future<String> _contentSummarySql(
    String where,
    List<Object?> args, {
    required int rows,
    String? bucket,
  }) async {
    final ts = bucket ?? 'timestamp';
    final r = await _db.rawQuery(
      'SELECT MIN($ts) AS minTs, MAX($ts) AS maxTs, '
      'COUNT(DISTINCT device_id) AS devices, '
      'SUM(CASE WHEN device_id IS NULL THEN 1 ELSE 0 END) AS unattributed '
      'FROM ${Db.tableHistory} WHERE $where',
      args,
    );
    final row = r.first;
    final n = rows;
    if (n == 0) return 'rows: 0';
    String at(Object? ms) =>
        DateTime.fromMillisecondsSinceEpoch((ms as num).toInt())
            .toIso8601String();
    // `COUNT(DISTINCT …)` skips NULLs, which is exactly the old
    // `whereType<String>().toSet().length`; the NULL rows are reported by the
    // `(+unattributed)` marker instead, never folded into the device count.
    final devices = (row['devices'] as num?)?.toInt() ?? 0;
    final unattributed = ((row['unattributed'] as num?)?.toInt() ?? 0) > 0;
    // Which build(s) RECORDED these rows. Listed because it is routinely
    // different from the exporting build named in the preamble, and
    // a reader who conflates the two draws wrong conclusions from missing data.
    final buildRows = await _db.rawQuery(
      'SELECT DISTINCT app_build AS b FROM ${Db.tableHistory} '
      'WHERE $where AND app_build IS NOT NULL',
      args,
    );
    final builds = buildRows.map((m) => m['b'] as String).toList()..sort();
    return 'rows: $n  '
        'range: ${at(row['minTs'])} .. ${at(row['maxTs'])}  '
        'devices: $devices${unattributed ? ' (+unattributed)' : ''}'
        '${builds.isEmpty ? '' : '  builds: ${builds.join(', ')}'}';
  }

  /// Distinct device ids present in history (NULL rows excluded).
  Future<List<String>> distinctDeviceIds() async {
    final rows = await _db.rawQuery(
      'SELECT DISTINCT device_id FROM ${Db.tableHistory} '
      'WHERE device_id IS NOT NULL ORDER BY device_id',
    );
    return rows.map((r) => r['device_id'] as String).toList(growable: false);
  }
}
