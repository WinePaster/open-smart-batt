/// OpenSmartBatt — settings controller (mockup screen 5).
///
/// Owns the live [AppSettings] and persists every mutation through
/// [SettingsRepo]. Other controllers ([TelemetryController],
/// [ConnectionController]) listen to this to react to the auto-log /
/// raw-packet-log / auto-reconnect / poll-interval toggles.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../data/data.dart';
import '../models/models.dart';

/// ChangeNotifier wrapper around the single persisted [AppSettings] row.
class SettingsController extends ChangeNotifier {
  /// The lint below suggests `{this._history}`, which does not compile: Dart
  /// forbids private named parameters.
  ///
  /// [isIOS] picks which background-monitoring field the [backgroundMonitoring]
  /// getter/setter reach (design 0047 Phase 1); injectable so tests can
  /// exercise both platforms' dispatch on one host. Defaults to the real
  /// platform.
  ///
  /// [pending] is the tracker every save is registered with, so closing the
  /// app waits for it; see [PendingWrites].
  SettingsController(this._repo,
      {HistoryRepo? history, bool? isIOS, PendingWrites? pending})
      // ignore: prefer_initializing_formals
      : _history = history,
        _isIOS = isIOS ?? Platform.isIOS,
        _pending = pending ?? PendingWrites();

  /// Optional: pruning needs it, everything else does not. Null in tests that
  /// only exercise settings.
  final HistoryRepo? _history;

  final SettingsRepo _repo;

  final PendingWrites _pending;

  /// Which platform's background-monitoring field this controller serves.
  final bool _isIOS;

  AppSettings _settings = AppSettings.defaults;
  bool _loaded = false;

  /// Current settings (defaults until [load] completes).
  AppSettings get settings => _settings;

  /// True once the persisted row has been read at least once.
  bool get loaded => _loaded;

  // Convenience pass-throughs the other controllers / UI read frequently.
  bool get autoReconnect => _settings.autoReconnect;
  int get pollIntervalMs => _settings.pollIntervalMs;

  /// The running platform's background-monitoring switch — Android's field or
  /// iOS's, never both (design 0047 Phase 1). ONE getter on purpose: the
  /// settings row and `ConnectionController._updateMonitor` both ask "is
  /// background monitoring on HERE", and giving them two fields to choose from
  /// is how a platform reads the other one's default. The fields stay separate
  /// underneath because their defaults differ (Android ON per FB-26, iOS OFF
  /// per 0047 Q4) and because iOS's stored Android column was never a choice —
  /// see [AppSettings.backgroundMonitoringIos].
  bool get backgroundMonitoring => _isIOS
      ? _settings.backgroundMonitoringIos
      : _settings.backgroundMonitoring;
  bool get keepScreenAwake => _settings.keepScreenAwake;

  /// Personal or advanced (design 0063). The navigation shell reads this on
  /// `initState` and again from its listener — it decides how many tabs exist.
  AppMode get mode => _settings.mode;
  AppThemeMode get themeMode => _settings.themeMode;

  /// Large (today's rendering, the default) or Small (the OS size alone).
  /// `app.dart` reads it to pick the app-side text factor.
  AppTextSize get textSize => _settings.textSize;

  /// 「允許橫式畫面」 (design 0105 Q2 = B). `app.dart` forwards it to
  /// `OrientationPolicy`.
  bool get allowLandscape => _settings.allowLandscape;

  /// 「搜尋訊號門檻」(dBm), or null for 不限制. Scan list only — see
  /// [AppSettings.scanRssiMin].
  int? get scanRssiMin => _settings.scanRssiMin;

  /// 「連線節奏」, or null for 預設 — see [AppSettings.linkPace].
  LinkPace? get linkPace => _settings.linkPace;
  AppLang get lang => _settings.lang;
  TempUnit get tempUnit => _settings.tempUnit;
  /// 🔴 **The STORED switch — what the user said, not whether the feature is
  /// running.** Since design 0063 the answer to "is speed on?" is
  /// [AppSettings.speedDetectionEffective], which folds [mode] in. These two
  /// pass-throughs exist for the Settings screen, which has to draw the user's
  /// own answer even while advanced mode is withholding the feature (Q9), and
  /// they are the wrong thing for anybody else to read. `app_mode_test.dart` H9
  /// greps `lib/` to keep that list closed.
  bool get speedDetection => _settings.speedDetection;
  SpeedUnit get speedUnit => _settings.speedUnit;

  /// The STORED switch — see [speedDetection], same rule, same reason.
  bool get gMeterEnabled => _settings.gMeterEnabled;
  String? get gCalibration => _settings.gCalibration;
  String? get homeLayout => _settings.homeLayout;
  RetentionPolicy get retention => _settings.retention;
  bool get rawPacketLog => _settings.rawPacketLog;

  /// The STORED 「顯示標記列」 switch (review Q11). Whether the bar actually
  /// shows also needs [rawPacketLog] — see [AppSettings.showMarkBar].
  bool get showMarkBar => _settings.showMarkBar;
  int get logMaxBytes => _settings.logMaxBytes;
  int? get logTrimBudget => _settings.logTrimBudget;

  /// The app-wide warning switch and its three tuning parameters (design 0080
  /// §3.6). See [AppSettings.alertsEnabled] for why the switch defaults OFF and
  /// for the one thing it must never be read to gate.
  bool get alertsEnabled => _settings.alertsEnabled;
  int get alertSustainSec => _settings.alertSustainSec;
  int get alertRepeatMin => _settings.alertRepeatMin;
  int get alertMaxPerEvent => _settings.alertMaxPerEvent;

  /// Load the persisted row (or defaults if none stored yet).
  Future<void> load() async {
    _settings = await _repo.loadSettings();
    _loaded = true;
    notifyListeners();
  }

  /// Replace the whole settings object (optimistic: notifies, then persists).
  Future<void> update(AppSettings next) async {
    if (next == _settings) return;
    _settings = next;
    notifyListeners();
    await _pending.track(_repo.saveSettings(next));
  }

  // --- per-field setters (UI binds switches/dropdowns to these) ---
  Future<void> setAutoReconnect(bool v) =>
      update(_settings.copyWith(autoReconnect: v));
  Future<void> setPollIntervalMs(int v) =>
      update(_settings.copyWith(pollIntervalMs: v));
  /// Writes the running platform's field only, mirroring the getter: an iOS
  /// toggle must not overwrite the Android column (the user may move
  /// platforms; each column keeps its own history).
  Future<void> setBackgroundMonitoring(bool v) => update(_isIOS
      ? _settings.copyWith(backgroundMonitoringIos: v)
      : _settings.copyWith(backgroundMonitoring: v));
  Future<void> setKeepScreenAwake(bool v) =>
      update(_settings.copyWith(keepScreenAwake: v));
  /// Switch between personal and advanced (design 0063).
  ///
  /// 🔴 It writes ONE field. Do not "tidy up" by also clearing
  /// [AppSettings.speedDetection] / [AppSettings.gMeterEnabled] here: Q9 rules
  /// that the stored switches survive the round trip, so a user who tries
  /// advanced mode and comes back finds their own choices intact. The
  /// withdrawal of those features is expressed by the effective getters, which
  /// change answer the instant this returns — nothing has to be written for it.
  Future<void> setMode(AppMode v) => update(_settings.copyWith(mode: v));

  Future<void> setThemeMode(AppThemeMode v) =>
      update(_settings.copyWith(themeMode: v));
  Future<void> setTextSize(AppTextSize v) =>
      update(_settings.copyWith(textSize: v));
  Future<void> setAllowLandscape(bool v) =>
      update(_settings.copyWith(allowLandscape: v));

  /// null = 不限制.
  Future<void> setScanRssiMin(int? v) => update(v == null
      ? _settings.copyWith(clearScanRssiMin: true)
      : _settings.copyWith(scanRssiMin: v));

  /// null = 預設. Only stores it; the caller pushes it to [BleService].
  Future<void> setLinkPace(LinkPace? v) => update(v == null
      ? _settings.copyWith(clearLinkPace: true)
      : _settings.copyWith(linkPace: v));

  /// Choose an accent set (design 0064), or null to go back to "never chose".
  ///
  /// Takes an ID rather than colours, matching what is stored — see
  /// [AppSettings.accentThemeId]. Null goes through `clearAccentTheme` for the
  /// same reason [setGCalibration] does: `copyWith` cannot otherwise express a
  /// nullable field being set back to null, and the difference between "never
  /// chose" and "chose the default" is one we want to keep.
  Future<void> setAccentTheme(String? id) => update(
      _settings.copyWith(accentThemeId: id, clearAccentTheme: id == null));
  Future<void> setLang(AppLang v) => update(_settings.copyWith(lang: v));
  Future<void> setTempUnit(TempUnit v) =>
      update(_settings.copyWith(tempUnit: v));

  /// The GPS speed master switch (design 0042 §3.9).
  ///
  /// Deliberately NOT the place the consent dialog lives. Turning this on has
  /// four consequences the user has to have been shown first, and a setter that
  /// asked for consent itself would make "write the setting" and "obtain
  /// consent" the same call — so any later caller (a restore-defaults, a test,
  /// a deep link) would either be blocked by a dialog it cannot answer or
  /// silently bypass the consent. The dialog belongs to the screen; this only
  /// records the answer.
  Future<void> setSpeedDetection(bool v) =>
      update(_settings.copyWith(speedDetection: v));

  Future<void> setSpeedUnit(SpeedUnit v) =>
      update(_settings.copyWith(speedUnit: v));

  /// The G meter master switch (design 0045 §3.5 / Q2).
  ///
  /// Same division of labour as [setSpeedDetection]: the confirmation dialog
  /// belongs to the screen, this only records the answer.
  ///
  /// ⚠️ Turning it OFF leaves [setGCalibration] alone on purpose. The mount has
  /// not moved because the user switched a feature off, and making them redo
  /// the wizard to get the feature back would be a punishment for trying it.
  /// "Zero the calibration" is its own row.
  Future<void> setGMeterEnabled(bool v) =>
      update(_settings.copyWith(gMeterEnabled: v));

  /// Store a completed calibration (`GForceCalibration.encode()`), or NULL to
  /// zero it (design 0045 §3.5 — the settings page's "校準歸零" row).
  ///
  /// 🔴 This is the ONLY writer of `settings.g_calibration`, and it goes
  /// through `AppSettings` rather than touching the column. A second path that
  /// wrote the column directly would be erased by the next `saveSettings` —
  /// see the `toMap` warning in `app_settings.dart`.
  Future<void> setGCalibration(String? v) => update(
      _settings.copyWith(gCalibration: v, clearGCalibration: v == null));

  /// Persist the home page's grid, or NULL to go back to the generated one.
  ///
  /// 🔴 NULL is the "restore defaults" write (design 0046 §4.9), and it is not
  /// the same as storing today's generated layout: the generator reflects the
  /// devices the user has AT RENDER TIME, so a unit saved next week appears by
  /// itself. A snapshot would freeze the list at the moment of the reset.
  Future<void> setHomeLayout(String? v) => update(
      _settings.copyWith(homeLayout: v, clearHomeLayout: v == null));

  /// A saved unit was re-keyed from [oldId] to [newId] (design 0077, FB-93):
  /// point this controller's home tiles at the new id, and persist that.
  ///
  /// 🔴 **Why this exists (2026-12-24 review).** `DeviceRepo.rebind` already
  /// moved the tiles in the DATABASE, inside the transaction that moved the
  /// record — and this controller never heard about it. Its copy still named
  /// [oldId], so the unit's card vanished from a custom home for the rest of
  /// the session (the grid drops tiles whose unit is not saved), and the next
  /// write of ANY setting — a theme change will do — saved the whole row back
  /// with the old ids, undoing the move for good.
  ///
  /// 🔑 It transforms the IN-MEMORY layout rather than re-reading the row.
  /// That is the copy every later save starts from, and it may be newer than
  /// the database: a save issued just before the rebind can still be queued
  /// behind the transaction and land after it with the old ids. This write is
  /// queued after that one and corrects it; a re-read could pick up either.
  ///
  /// ⚠️ The in-memory change is SYNCHRONOUS ([update] assigns, then notifies,
  /// then awaits the write), so a caller that invokes this straight after the
  /// rebind's commit — with no await in between — leaves no moment in which a
  /// save could start from the stale copy. [DeviceController.rebind] does.
  ///
  /// Same transform as the repo's, deliberately: one tile list, every tile on
  /// [oldId] re-keyed, nothing else touched. A no-op (no write) when no tile
  /// names [oldId].
  Future<void> rebindHomeLayout(String oldId, String newId) {
    final layout = HomeLayout.decode(_settings.homeLayout);
    if (layout == null || !layout.tiles.any((t) => t.deviceId == oldId)) {
      return Future<void>.value();
    }
    final moved = HomeLayout([
      for (final t in layout.tiles)
        t.deviceId == oldId ? t.copyWith(deviceId: newId) : t,
    ]);
    return update(_settings.copyWith(homeLayout: moved.encode()));
  }
  /// Change how long history is kept, then apply it immediately.
  ///
  /// Applying on change is the honest behaviour: the user picked "30 days"
  /// expecting older rows to be gone, not to linger until the next launch.
  /// Shortening the window DELETES data and cannot be undone — the UI copy
  /// says so, and since Owner ruling 2026-12-24 (review Q9) the screen asks
  /// first whenever [retentionShrinkImpact] says rows would go.
  ///
  /// [now] is the clock the prune measures from. The screen passes the SAME
  /// instant it showed the user in the confirmation, so the rows removed are
  /// exactly the rows it counted — not the ones that crossed the cutoff while
  /// the dialog was open.
  Future<void> setRetention(RetentionPolicy v, {DateTime? now}) async {
    await update(_settings.copyWith(retention: v));
    await pruneHistory(now: now);
  }

  /// The instant before which [policy] deletes history, measured from [now];
  /// null for [RetentionPolicy.forever].
  ///
  /// 🔑 The only place the cutoff is computed — [pruneHistory] and
  /// [retentionShrinkImpact] both come here, so the date the confirmation
  /// names and the date the prune uses cannot disagree.
  static DateTime? retentionCutoff(RetentionPolicy policy, DateTime now) {
    final age = policy.maxAge;
    return age == null ? null : now.subtract(age);
  }

  /// What switching to [next] would delete, or null when it deletes nothing.
  ///
  /// Owner ruling 2026-12-24 (review Q9): a mis-tap on the segmented control
  /// used to erase everything older than 30 days in one touch, while 「清除歷史」
  /// right below it asks first. Null — no question — when [next] is not
  /// SHORTER than the current window (lengthening never deletes), when no
  /// history repo was injected, or when no row is old enough to go: a
  /// confirmation for "delete 0 rows" would teach the user to tap through it.
  Future<({DateTime cutoff, int rows})?> retentionShrinkImpact(
      RetentionPolicy next, {required DateTime now}) async {
    final history = _history;
    final nextAge = next.maxAge;
    if (history == null || nextAge == null) return null;
    final currentAge = _settings.retention.maxAge;
    if (currentAge != null && nextAge >= currentAge) return null;
    final cutoff = retentionCutoff(next, now)!;
    final rows = await history.countOlderThan(cutoff);
    return rows == 0 ? null : (cutoff: cutoff, rows: rows);
  }

  /// Drop history older than the retention window. No-op for
  /// [RetentionPolicy.forever], and when no history repo was injected.
  Future<void> pruneHistory({DateTime? now}) async {
    final cutoff = retentionCutoff(_settings.retention, now ?? DateTime.now());
    final history = _history;
    if (cutoff == null || history == null) return;
    await history.deleteOlderThan(cutoff);
  }
  /// The app-wide warning switch (design 0080 §3.7.3, Q4).
  ///
  /// Same division of labour as [setSpeedDetection] and [setGMeterEnabled]: the
  /// first-run explanation and the OS permission prompt belong to the SCREEN,
  /// this only records the answer. A setter that asked for permission itself
  /// would make "write the setting" and "obtain consent" one call, so any later
  /// caller — a restore-defaults, a test, a deep link from a notification —
  /// would either block on a dialog it cannot answer or bypass the consent.
  ///
  /// 📌 P2 stores it and shows it. Nothing reads it to decide anything yet; the
  /// permission flow and the evaluator arrive together in P3, because they share
  /// one gate and splitting them would give that gate two versions.
  Future<void> setAlertsEnabled(bool v) =>
      update(_settings.copyWith(alertsEnabled: v));

  /// Seconds a reading must stay past a threshold before it counts (§3.3.1 —
  /// seconds, never sample counts). Clamped to the offered range here as well as
  /// in [AppSettings.fromMap]: the stepper is one caller, and the clamp belongs
  /// where the value is written rather than only where it is read back.
  Future<void> setAlertSustainSec(int v) => update(_settings.copyWith(
      alertSustainSec: _clamp(v, AppSettings.alertSustainMinSec,
          AppSettings.alertSustainMaxSec)));

  Future<void> setAlertRepeatMin(int v) => update(_settings.copyWith(
      alertRepeatMin: _clamp(v, AppSettings.alertRepeatMinMinutes,
          AppSettings.alertRepeatMaxMinutes)));

  Future<void> setAlertMaxPerEvent(int v) => update(_settings.copyWith(
      alertMaxPerEvent: _clamp(v, AppSettings.alertMaxPerEventMin,
          AppSettings.alertMaxPerEventMax)));

  static int _clamp(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

  Future<void> setRawPacketLog(bool v) =>
      update(_settings.copyWith(rawPacketLog: v));
  Future<void> setShowMarkBar(bool v) =>
      update(_settings.copyWith(showMarkBar: v));
  Future<void> setLogMaxBytes(int v) =>
      update(_settings.copyWith(logMaxBytes: v));

  /// Reset every field to factory defaults.
  Future<void> resetToDefaults() async {
    _settings = AppSettings.defaults;
    notifyListeners();
    await _pending.track(_repo.resetToDefaults());
  }
}
