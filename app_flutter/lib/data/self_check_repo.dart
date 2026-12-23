/// OpenSmartBatt — the `capacitor_self_check` table (schema v34, review Q2).
///
/// One row per unit: the last super-capacitor self-check outcome THIS PHONE
/// saw, and how many in a row it has seen fail. Owner ruling 2026-12-24
/// (review Q2): remember it across app restarts.
///
/// 🔴 **Why it is remembered at all — it is a safety record first and a
/// display second.** Owner's ruling 2026-12-06 (analysis 2026.12.06-001): a
/// unit driven to its fifth failed check in one sitting stopped accepting the
/// restore write. The answer then was one extra confirmation before checking a
/// unit whose last check failed — held in memory, so it vanished with the
/// process, and the same unit could be taken to that point across a few app
/// launches without ever being asked twice. This table is what makes the
/// question survive a restart.
///
/// 🔑 **Keyed by the BLE id the in-memory guard always used**
/// (`ConnectionController.connectedDeviceId`), and NOT a column on
/// `saved_devices`, on purpose:
///  * a unit nobody saved gets checked too (design 0055 made "connected, never
///    saved" an ordinary way to use the app) and needs the same protection;
///  * deleting a saved record must not erase the safety memory — the unit is
///    still the unit;
///  * the one id change the app knows how to follow, a rebind (design 0077,
///    FB-93), moves the row along with the saved record (`DeviceRepo.rebind`).
///
/// ⚠️ **What it is NOT**: the unit's own counter. The app cannot read that, so
/// [SelfCheckRecord.failStreak] is "failed checks this phone saw in a row",
/// and the screen says so. Another phone, the vendor app, or a check run
/// before this build existed is invisible to it.
library;

import 'package:sqflite/sqflite.dart';

import '../demo/demo_device.dart';
import 'app_database.dart';

/// The last self-check outcome this phone saw on one unit.
class SelfCheckRecord {
  const SelfCheckRecord({
    required this.deviceId,
    required this.checkedAt,
    required this.failed,
    required this.failStreak,
  });

  /// The BLE id the guard is keyed by — see the library comment.
  final String deviceId;

  /// When this phone saw the outcome (wall clock).
  final DateTime checkedAt;

  /// Whether that outcome was a failure.
  final bool failed;

  /// Consecutive failures this phone has seen, ending with this one; 0 after
  /// a pass. Never the unit's own counter.
  final int failStreak;

  /// The record that follows this one when the next outcome is [failed].
  ///
  /// A pass resets the streak to 0; a fail extends it from the previous fail,
  /// or starts at 1 after a pass or with no record.
  static SelfCheckRecord next(
    SelfCheckRecord? previous, {
    required String deviceId,
    required DateTime at,
    required bool failed,
  }) =>
      SelfCheckRecord(
        deviceId: deviceId,
        checkedAt: at,
        failed: failed,
        failStreak: failed
            ? ((previous?.failed ?? false) ? previous!.failStreak : 0) + 1
            : 0,
      );

  Map<String, Object?> toMap() => <String, Object?>{
        'device_id': deviceId,
        'checked_at': checkedAt.millisecondsSinceEpoch,
        'failed': failed ? 1 : 0,
        'fail_streak': failStreak,
      };

  /// Null for a row this build cannot read, rather than a throw: a record
  /// that fails to decode must not stop the app from starting.
  static SelfCheckRecord? fromMap(Map<String, Object?> row) {
    final id = row['device_id'];
    final at = row['checked_at'];
    final failed = row['failed'];
    if (id is! String || at is! num || failed is! num) return null;
    final streak = row['fail_streak'];
    return SelfCheckRecord(
      deviceId: id,
      checkedAt: DateTime.fromMillisecondsSinceEpoch(at.toInt()),
      failed: failed.toInt() == 1,
      failStreak: streak is num && streak >= 0 ? streak.toInt() : 0,
    );
  }

  @override
  String toString() =>
      'SelfCheckRecord($deviceId, $checkedAt, failed=$failed, '
      'streak=$failStreak)';
}

/// Reads + the one write over `capacitor_self_check`.
class SelfCheckRepo {
  SelfCheckRepo(this._db);

  final Database _db;

  /// Every stored record — read once, at startup, before the controller that
  /// consults them exists (`AppServices.create`).
  Future<List<SelfCheckRecord>> readAll() async {
    final rows = await _db.query(Db.tableSelfCheck);
    return [for (final r in rows) ?SelfCheckRecord.fromMap(r)];
  }

  /// Replace [record]'s unit's row.
  Future<void> write(SelfCheckRecord record) async {
    // design 0097: demo data never enters the database. A demo unit cannot be
    // sent a real self-check anyway; this is the floor, not the gate.
    if (isDemoDeviceId(record.deviceId)) return;
    await _db.insert(
      Db.tableSelfCheck,
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
