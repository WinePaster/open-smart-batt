/// OpenSmartBatt — app settings model (mockup screen 5).
///
/// PURE Dart. Persisted as a single key/value row set in our SQLite.
library;

/// Display language. [system] follows the device locale.
enum AppLang { system, zhHant, en }

/// Temperature display unit.
enum TempUnit { celsius, fahrenheit }

/// Speed display unit (design 0042 §3.6).
///
/// APP-WIDE, unlike the watchface (design 0034 Q3, bound to the device). The
/// reason the layout is per device — "each unit is asked a different question"
/// — has no counterpart here: a unit preference follows the PERSON, and nobody
/// reads km/h on one battery and mph on the next.
///
/// The name is a wire value: it is written to `settings.speed_unit`. Internally
/// speed is always metres per second; this only decides how it is rendered.
enum SpeedUnit { kmh, mph }

/// App theme preference. [auto] follows the OS (system) brightness. DEFAULT is
/// [light].
enum AppThemeMode { light, dark, auto }

/// How large the app draws text, ON TOP of the OS font-size setting
/// (owner ruling 2026-11-13: two levels, Large is the default).
///
/// 🔑 **[large] IS today's app, to the pixel.** Every build before this
/// setting multiplied the OS text scale by a fixed app-side bump
/// (`AppTheme.baseTextScale`); Large keeps exactly that. [small] drops the
/// bump, so text is the size the OS setting alone asks for.
///
/// The numeric factor deliberately does NOT live here: this file is pure Dart
/// and stores the CHOICE, the same split as [AppSettings.accentThemeId] (id
/// here, colours in `theme/`). `AppTheme.appTextScaleFor` maps it.
///
/// Persisted by `.name` in `settings.text_size` (schema v27). An unreadable or
/// absent value decodes to [large] and never throws — see
/// [AppSettings._textSizeFromMap].
enum AppTextSize {
  /// The OS scale times the app's own bump — what every build before this
  /// setting rendered. Every install, new or upgraded, starts here.
  large,

  /// The OS scale alone, no app-side bump.
  small,
}

/// Which shape of the app the user wants (design 0063). DEFAULT [personal].
///
/// 🔑 **[personal] IS today's app, to the byte.** Same four tabs, same startup
/// tab, same effective value for every switch. The entire feature is the other
/// value: [advanced] hides the home grid and, because of that, withdraws the
/// three things that only ever lived on it.
///
/// ONE two-valued setting rather than a list of visible tabs (§3.0.1), and that
/// was a decision: a list makes "no tabs at all" and "only Settings" states the
/// program can represent, and neither should exist. The two modes differ in
/// exactly one tab, so a bool-shaped thing is the honest model of them.
///
/// Persisted by `.name` in `settings.app_mode` (schema v18). An unreadable or
/// absent value decodes to [personal] and never throws — see
/// [AppSettings._appModeFromMap].
enum AppMode {
  /// Home・Devices・History・Settings. Speed, G meter and full screen all
  /// available. Every install, new or upgraded, starts here.
  personal,

  /// Devices・History・Settings — no home grid.
  ///
  /// 🔴 The name is the second one this had. It shipped through design as
  /// "diagnostic mode" and was renamed on the owner's ruling (§0.8 Q8), because
  /// the mode diagnoses nothing: someone reading "diagnostic" goes looking for
  /// raw frames and undecoded fields and finds three ordinary tabs. "Advanced"
  /// promises only what it delivers — skip the dashboard, go straight to the
  /// units.
  advanced,
}

/// How long recorded telemetry history is kept.
///
/// 🔴 **The default is [days90] for a NEW INSTALL and [forever] for everyone
/// who already had this app** (design 0061 T8a, ruled 2026-08-14). Those are
/// two different mechanisms and both are deliberate: the constructor default
/// below applies only where no settings row has ever been written, while an
/// existing phone's stored value is simply read back. Nothing writes over it.
///
/// This REPLACED an "auto-log" on/off switch. That switch's only effect was
/// whether history rows were written at all, which made it the history
/// feature's master off button — and the people who turned it off were exactly
/// the people who later could not produce data when asked for it.
///
/// ~~A year of history costs about 6 MB, so the storage argument it existed for
/// never held.~~
/// 🔴 **That sentence stopped being true on 2026-08-14 and is struck rather
/// than deleted, because it is the recorded reason the auto-log switch went
/// away.** Design 0061 (FB-71) stores one row per SECOND instead of one per
/// minute, so a year is about **360 MB per unit**, not 6 MB — sixty times the
/// number the argument was made on. The conclusion (record unconditionally, let
/// the user choose how long to KEEP) still stands, but it now stands on a cost
/// worth showing rather than on one too small to mention, which is why Settings
/// displays what history is occupying.
///
/// The useful control is how long to keep, not whether to record.
enum RetentionPolicy {
  days30,

  /// The default for a FRESH INSTALL since design 0061 — about 90 MB per unit
  /// at second resolution, against unbounded growth. It is a new phone's
  /// starting point, never an upgrade's.
  days90,
  days365,

  /// Never prune. **The default for every phone that already had this app**, and
  /// it stays that way: a diagnostic app should not silently discard the
  /// dealer's history, and nobody should lose data merely by upgrading.
  ///
  /// 🔴 **The known cost, recorded because it was accepted knowingly** (design
  /// 0061 §3.8.2): the dealer's phones are both the largest histories and the
  /// ones this protects, so at 360 MB/unit/year they grow without a ceiling.
  /// The exits are that they can change it themselves, and that Settings now
  /// shows what it is costing. This is a trade-off that was made, not one that
  /// was missed.
  forever;

  /// Age beyond which rows are pruned, or null for [forever].
  Duration? get maxAge => switch (this) {
        RetentionPolicy.days30 => const Duration(days: 30),
        RetentionPolicy.days90 => const Duration(days: 90),
        RetentionPolicy.days365 => const Duration(days: 365),
        RetentionPolicy.forever => null,
      };
}

/// 「連線節奏」— the connection priority asked of Android after every link
/// comes up (schema v31). NULL on [AppSettings.linkPace] = ask nothing, the
/// default. Names match flutter_blue_plus `ConnectionPriority`; the mapping
/// lives in `ble_service.dart` so this file stays free of plugin imports.
enum LinkPace { lowPower, balanced, high }

/// All user-configurable settings. Defaults match the mockup's shown state
/// (raw-packet diagnostics OFF by default).
class AppSettings {
  // --- connection ---
  /// Auto-reconnect when the link drops.
  final bool autoReconnect;

  /// Telemetry poll / keep-alive interval (ms). Mockup options: 500/1000/2000.
  final int pollIntervalMs;

  /// Keep monitoring while the app is backgrounded / the screen is off, via the
  /// Android foreground service. Defaults ON — without it the OS freezes the
  /// process and telemetry stops, which is the whole problem.
  ///
  /// ANDROID's switch. iOS has its own field ([backgroundMonitoringIos]) with
  /// the opposite default, and `SettingsController` picks which one the single
  /// UI row reads and writes — see that field for why they cannot share a
  /// column.
  final bool backgroundMonitoring;

  /// iOS: keep recording while the app is backgrounded / the screen is off,
  /// via the `bluetooth-central` background mode plus notify-driven keep-alive
  /// (design 0047 Phase 1). DEFAULT OFF (Q4 ruling): background execution
  /// costs battery, iOS scheduling and Low Power Mode bound what it can
  /// deliver, and a default must not promise what §2.4's wire evidence could
  /// not — so the user opts in, shown copy that says "recorded for as long as
  /// the connection can be maintained", never "always connected". Minutes
  /// where the app is suspended AND the link is down leave no history rows;
  /// that gap is honest and deliberate (G2).
  ///
  /// A separate column from [backgroundMonitoring], not a shared one, because
  /// every iOS row already stores `background_monitoring = 1`: the Android
  /// default was persisted by `toMap` on every settings change while the iOS
  /// switch was DISABLED (FB-26), so the stored 1 was never a choice an iOS
  /// user made. Reading it as "on" after this feature ships would upgrade
  /// every iOS user into background execution nobody asked for — the exact
  /// self-granting upgrade the [speedDetection] decoder note forbids. A fresh
  /// column whose NULL reads OFF is the only migration that keeps both
  /// platforms' histories truthful.
  final bool backgroundMonitoringIos;

  /// Keep the *screen* from turning off while connected. Handy when the phone
  /// is mounted and you want to watch the numbers while riding.
  ///
  /// This is NOT a background-execution setting; it used to be called
  /// `backgroundKeepAlive`, which is what it was named while it was the only
  /// mitigation available, but it only ever drove a wakelock. Persisted under
  /// the original `background_keep_alive` column so existing choices survive
  /// (SQLite RENAME COLUMN needs 3.25+, i.e. API 30, and minSdk here is 24).
  final bool keepScreenAwake;

  // --- display ---
  /// Personal or advanced (design 0063). DEFAULT [AppMode.personal].
  ///
  /// Reaches further than the tab it removes: it is the left-hand half of
  /// [speedDetectionEffective] and [gMeterEffective], so switching to
  /// [AppMode.advanced] takes the speed card out of every generated home
  /// layout, closes the GNSS gate, stops the accelerometer stream and flips
  /// both export-header lines to `off` — without touching what the user stored.
  final AppMode mode;

  /// Theme preference (light / dark / auto). DEFAULT [AppThemeMode.light].
  final AppThemeMode themeMode;

  /// Text size on top of the OS setting (schema v27). DEFAULT
  /// [AppTextSize.large], which is today's rendering — see [AppTextSize].
  final AppTextSize textSize;

  /// 「允許橫式畫面」/ "Allow landscape" (design 0105 Q2 = B, schema v28).
  /// DEFAULT false: phones stay portrait unless the user turns this on.
  ///
  /// It decides ORIENTATION only — `OrientationPolicy` also allows landscape
  /// by itself on a window whose shortest side is ≥ 600 dp (Q3 = A), and the
  /// landscape layout follows the window's shape, not this switch.
  final bool allowLandscape;

  /// 「搜尋訊號門檻」— the weakest RSSI (dBm) the 搜尋裝置 list still shows
  /// (schema v30). NULL = 不限制 (no limit), the DEFAULT.
  ///
  /// 何先生 request 2026-11-15; owner ruling: it filters the SCAN LIST ONLY.
  /// Saved devices, auto-connect, the multi-link presence scan and the pinned
  /// linked-but-unsaved row never read it — a threshold that could stop the
  /// user's own unit from reconnecting would fail silently, and that is the
  /// failure the ruling ruled out.
  ///
  /// 🔴 NULL is MEANING ("no limit"), like [accentThemeId]: `copyWith` cannot
  /// express going back to it — [clearScanRssiMin] is how 不限制 does it.
  /// Only the values in [scanRssiMinOptions] are ever stored; `fromMap` reads
  /// anything else as no limit, because the safe failure of a filter is to
  /// show everything.
  final int? scanRssiMin;

  /// The choices the settings row steps through, weakest first (after 不限制).
  static const List<int> scanRssiMinOptions = <int>[-90, -85, -80, -75, -70, -65];

  /// 「連線節奏」(schema v31), or NULL for 預設 (ask nothing — every build
  /// before 26111701 behaved this way). Android only; iOS ignores it.
  ///
  /// Remembered since owner ruling 2026-11-17 (feedback 2026.11.17/002: a ROG
  /// Phone 9 Pro that dropped a 0169 battery 49 times in 39 min held it for
  /// 50 min once 低功耗 was chosen — and the choice used to reset on every
  /// app restart). 🔴 NULL is MEANING, like [scanRssiMin]: [clearLinkPace] is
  /// the way back to 預設; unknown stored names read as 預設.
  final LinkPace? linkPace;

  /// The chosen accent set's id (design 0064), or NULL for "never chose".
  ///
  /// 🔴 The CHOICE is stored, never the colours. Storing the three hex values
  /// would weld a user's pick to whatever the palette happened to be that
  /// week, and the six sets are expected to be re-tuned once they have been
  /// seen on real screens — after which every early adopter would be frozen on
  /// the version we corrected, and no column could tell us apart from someone
  /// who had typed those hexes in by hand. With an id, re-tuning is editing a
  /// constant.
  ///
  /// 🔴 NULL is MEANING, like [homeLayout] and [gCalibration]: "has never
  /// chosen", which is not the same fact as "chose amber" even though both
  /// render identically today. `copyWith` therefore cannot express going back
  /// to it — [clearAccentTheme] is how "restore the default" does it.
  ///
  /// ⚠️ Stored WITH a `theme:` prefix (`theme:azure`). The prefix costs six
  /// characters per row and buys the arbitrary-colour phase a format that does
  /// not have to guess: design 0064's Phase 2 writes `custom:2E7DF7/6FD8FF`,
  /// and without a prefix the decoder would have to infer meaning from a
  /// string's SHAPE — while `F6A821` is simultaneously a legal set id. That is
  /// the FB-32 mistake (letting shape or absence carry meaning) in a new place.
  final String? accentThemeId;
  final AppLang lang;
  final TempUnit tempUnit;

  /// Master switch for the GPS speed feature (design 0042 §3.9). DEFAULT OFF.
  ///
  /// Off is not a cosmetic default. Turning it on costs a location permission
  /// on a battery app, continuous GNSS while the dashboard is open, and — the
  /// part the consent dialog has to say out loud — a timestamped speed series
  /// inside every diagnostic export. So it is reached only through an explicit
  /// four-point confirmation, and the OS prompt follows the user's "enable"
  /// rather than arriving out of nowhere.
  ///
  /// Its reach is wider than one card: with this off, `renderedModules` drops
  /// `speed` from whatever face named it, so no speed card is ever built, the
  /// GNSS gate's first condition never opens, and "off ⇒ nothing lands" is true
  /// by construction rather than by a second check.
  ///
  /// ⚠️ That filtering used to happen at the FACE layer — [Watchface.riding]
  /// fell back to `standard` outright. Design 0045 moved it down to the MODULE
  /// layer because `riding` can now be kept alive by the G meter alone, and a
  /// face-level answer would then have laid out `speed` for someone who never
  /// saw the location consent dialog. The guarantee is unchanged; the layer it
  /// is enforced at is not.
  ///
  /// 🔴 **This field is what the USER SAID, and only that.** Since design 0063
  /// it is no longer the answer to "is speed on?" — [mode] can withhold the
  /// feature without touching it, and [speedDetectionEffective] is the value
  /// every consumer must read. Keeping the two apart is design 0063 Q9: a user
  /// who tries advanced mode and comes back must find their own switch where
  /// they left it, not silently turned off on their behalf.
  final bool speedDetection;

  /// Is the speed feature actually ON right now — the value everything except
  /// the Settings switch itself must read (design 0063 §3.0.3).
  ///
  /// 🔑 **ONE place folds stored value + mode into an answer, and this is it.**
  /// It lives on [AppSettings] rather than on a controller for
  /// [phoneModuleAvailable]'s reason (`display_module.dart`): that function's
  /// doc calls itself the single fact both drawing surfaces share, and it takes
  /// an [AppSettings]. A fold done anywhere upstream would be a second decision
  /// point sitting next to the one that exists to prevent second decision
  /// points — and the failure mode is not a crash, it is an export header that
  /// says `speed detection: on` beside an empty column, months later, to
  /// somebody who cannot ask us what happened.
  ///
  /// `app_mode_test.dart` H9 greps `lib/` to keep the consumer list closed.
  bool get speedDetectionEffective => mode == AppMode.personal && speedDetection;

  /// km/h or mph for every speed on screen. DEFAULT [SpeedUnit.kmh].
  final SpeedUnit speedUnit;

  /// The home page's stored grid, as `HomeLayout.encode()`'s JSON — or NULL
  /// when the user has never opened the editor (design 0046 §3.3).
  ///
  /// 🔴 NULL is a MEANING, not an absence of data: it says "generate the layout
  /// from the devices I have", so a unit saved next week appears by itself.
  /// Writing a snapshot of today's default instead would freeze that. It is
  /// also why "restore default layout" writes NULL rather than a computed
  /// layout (design 0046 §4.9).
  ///
  /// Stored as TEXT in a column design 0042's v12 migration created on this
  /// feature's behalf (0046 R24) — hence a column that existed for a release
  /// before anything wrote it.
  final String? homeLayout;

  /// Master switch for the G meter (design 0045 §3.5 / Q2). DEFAULT OFF.
  ///
  /// INDEPENDENT of [speedDetection], and that was ruled rather than assumed
  /// (Q2): the G meter reads the accelerometer, needs no location permission
  /// and no GNSS, so hanging it under the speed switch would force anyone who
  /// wants it to accept a GPS consent they have no use for.
  ///
  /// "Independent" is not "free", though. Turning it on still passes a
  /// confirmation, because Q4 ruled that G values are RECORDED: longitudinal
  /// and lateral G reach the history table and every export. Two consequences,
  /// two sentences in the dialog.
  ///
  /// On alone shows nothing. The card needs a valid calibration as well —
  /// see [gCalibration] and `GForceController.available`.
  ///
  /// 🔴 Like [speedDetection], this is WHAT THE USER SAID and not whether the
  /// feature is running — read [gMeterEffective] for that.
  final bool gMeterEnabled;

  /// Is the G meter actually ON right now (design 0063 §3.0.3). See
  /// [speedDetectionEffective] for why the fold lives here and nowhere else.
  ///
  /// ⚠️ Availability still needs a calibration on top of this
  /// (`GForceController.available`); this only replaces the switch half.
  bool get gMeterEffective => mode == AppMode.personal && gMeterEnabled;

  /// The phone→vehicle rotation, as `GForceCalibration.encode()`'s JSON — or
  /// NULL when the mount has never been calibrated (design 0045 §3.2).
  ///
  /// 🔴 NULL is the honest state, not a missing value, which is why the column
  /// is nullable with no default: "not calibrated yet" is not some particular
  /// matrix. An identity matrix as a default would be worse than useless — it
  /// would mean "the phone's own axes are the bike's", which is false for every
  /// mount anyone actually uses, and it would produce confident numbers under
  /// labels naming directions the app cannot know.
  ///
  /// APP-WIDE, like [speedUnit] and unlike the watchface (design 0045 Q6): a
  /// calibration describes the phone and the frame it is strapped to. Which
  /// battery happens to be connected has nothing to do with it — a power bank
  /// may not even be on the bike.
  ///
  /// Stored as TEXT in a column design 0042's v12 migration created on this
  /// feature's behalf — hence a column that existed for a release before
  /// anything wrote it.
  final String? gCalibration;

  // --- alerts (design 0080 §3.6, schema v22) ---
  /// App-wide master switch for threshold warnings. **DEFAULT OFF** (§3.7.3,
  /// owner ruling Q4).
  ///
  /// 🔴 Off is the ruling, not a placeholder, and the reason is iOS-shaped: a
  /// notification permission is asked once, and a reflexive "Don't Allow" cannot
  /// be undone from inside the app. So the prompt has to follow the user's own
  /// "turn this on" rather than arrive at launch. Same reasoning as
  /// [backgroundMonitoringIos]'s default and as [speedDetection]'s.
  ///
  /// ⚠️ **What this switch does NOT gate is evaluation** (§0.2.1). Design 0080
  /// puts the gate on the last step — sending a notification — so the advisory
  /// line and the history colouring keep working for everybody. Anything that
  /// reads this to decide whether to COMPUTE a threshold has moved the gate
  /// forward and turned an interruption preference into a feature regression.
  ///
  /// 📌 P2 stores and shows it; nothing consumes it yet (the evaluator has no
  /// caller until P3). That is the deliberate P2/P3 line, not an oversight.
  final bool alertsEnabled;

  /// How long a reading must stay past the threshold before it counts as a
  /// warning, in SECONDS (§3.3). DEFAULT 5.
  ///
  /// 🔑 Seconds, not samples, and §3.3.1 is emphatic about why: `_onTelemetry`
  /// fires once per decoded FRAME, and a second carries several frames from
  /// several selectors, so "5 samples" is 5 s on one product family and 1.5 s on
  /// another. A number the UI puts in front of a user has to mean the same thing
  /// on every unit.
  final int alertSustainSec;

  /// Minutes between repeat notifications while one event is still open (§3.3).
  /// DEFAULT 15.
  final int alertRepeatMin;

  /// How many notifications one event may produce before going quiet until it
  /// clears (§3.3). DEFAULT 3.
  final int alertMaxPerEvent;

  /// The ranges the settings steppers offer. Stored values outside them are
  /// clamped by [fromMap] rather than rejected — a row hand-edited to 0 s would
  /// otherwise make every transient blip a warning.
  static const int alertSustainMinSec = 1;
  static const int alertSustainMaxSec = 60;
  static const int alertRepeatMinMinutes = 1;
  static const int alertRepeatMaxMinutes = 120;
  static const int alertMaxPerEventMin = 1;
  static const int alertMaxPerEventMax = 10;

  // --- data ---
  /// How long history is kept. Telemetry is ALWAYS recorded while connected —
  /// there is no longer a switch that stops it — and this only decides when old
  /// rows are pruned.
  final RetentionPolicy retention;

  // --- diagnostics ---
  /// Log raw TX/RX BLE packets as hex. DEFAULT ON since schema v32 (owner
  /// ruling 2026-11-25) — see `Db.schemaVersion` v32 in `app_database.dart`.
  final bool rawPacketLog;

  /// 「顯示標記列」 — the device page's 「標記你正在做的事」 bar (schema v34).
  /// DEFAULT false, for new installs and upgrades alike.
  ///
  /// Owner ruling 2026-12-24 (review Q11). The bar was gated on [rawPacketLog]
  /// alone, on the premise that a phone logging raw packets belongs to someone
  /// helping with the research. v32 made that log ON for everyone, so the
  /// premise went and every owner got the bar. It now needs BOTH: this switch,
  /// and [rawPacketLog] — the second half is the bar's own invariant (a mark
  /// with no packets beside it correlates with nothing; see
  /// `capture_mark_bar.dart`) and is not relaxed by turning this on.
  final bool showMarkBar;

  /// Diagnostic log size cap (bytes) before rotation, or
  /// [unlimitedLogBytes] for no rotation at all.
  final int logMaxBytes;

  /// Sentinel for "no cap": stored as 0 because the column is INTEGER NOT NULL
  /// and 0 bytes is not a budget anyone could mean literally. Callers that trim
  /// must go through [logTrimBudget] rather than compare against this directly.
  static const int unlimitedLogBytes = 0;

  /// The budgets the UI offers, in display order (unlimited last). `fromMap`
  /// normalises anything else to [defaultLogMaxBytes] — a stored value outside
  /// this set would leave the segmented control with NOTHING selected (it
  /// matches on `==`), which reads as a broken screen rather than a stale
  /// preference. That same normalisation is what retires the old 20 MB tier
  /// (offered 2026-07-29 → 2026-08-11): a stored 20 reads back as the default.
  ///
  /// 50 MB added 2026-11-16 (owner ruling, after a realme 9 Pro+ user whose
  /// export of a near-cap log hung): a smaller tier for whoever wants one.
  /// The default stays 100 MB — the hang itself is fixed by streaming the
  /// export, not by the cap.
  static const List<int> logMaxBytesOptions = [
    50 * 1024 * 1024,
    100 * 1024 * 1024,
    unlimitedLogBytes,
  ];

  /// The cap to actually trim to, or null when the user chose unlimited —
  /// which is [LogRepo.insertLog]'s existing "don't trim" contract.
  int? get logTrimBudget =>
      logMaxBytes == unlimitedLogBytes ? null : logMaxBytes;

  /// Default diagnostic-log budget. Raised from 5 MB on 2026-07-29: field logs
  /// run about 13 KB/min while connected, so 5 MB started rotating after ~6.5 h
  /// of dense capture — and rotation drops the OLDEST rows, which is exactly
  /// where the connect-time GATT dump and metadata burst live.
  /// Raised again from 20 MB on 2026-08-11: a field device logging all day
  /// hit the 20 MB cap in under two weeks and rotation silently dropped its
  /// ten oldest sessions before anyone exported. 100 MB buys roughly 5× that
  /// horizon at a cost that is negligible on any phone that runs this app.
  /// The default stays a FINITE cap even though unlimited is now offered:
  /// unbounded growth (~13 KB/min while connected) is a choice the user
  /// should make, not inherit.
  static const int defaultLogMaxBytes = 100 * 1024 * 1024;

  const AppSettings({
    this.autoReconnect = true,
    this.pollIntervalMs = 1000,
    this.backgroundMonitoring = true,
    this.backgroundMonitoringIos = false,
    this.keepScreenAwake = false,
    // 🔴 Not merely "the sensible default" — it is the ONLY default that keeps
    // design 0063's central promise (personal mode == today's app). `fromMap`
    // falls back to the same value for an upgraded row, so new installs and old
    // ones land in the same place without a T8a-style split.
    this.mode = AppMode.personal,
    this.themeMode = AppThemeMode.light,
    // 🔴 Large is not merely "the sensible default": it is the only one that
    // leaves every existing screen unchanged. `fromMap` falls back to the same
    // value for an upgraded row, so new installs and old ones agree.
    this.textSize = AppTextSize.large,
    // Off: an upgraded install keeps exactly the portrait lock it had.
    this.allowLandscape = false,
    // NULL = 不限制: an upgraded install keeps the unfiltered list it had.
    this.scanRssiMin,
    // NULL = 預設: an upgraded install asks nothing, exactly as before.
    this.linkPace,
    this.accentThemeId,
    this.lang = AppLang.zhHant,
    this.tempUnit = TempUnit.celsius,
    this.speedDetection = false,
    this.speedUnit = SpeedUnit.kmh,
    this.gMeterEnabled = false,
    this.gCalibration,
    this.homeLayout,
    // 🔴 NEW INSTALLS ONLY (design 0061 T8a). A phone that has ever written a
    // settings row reads its own value back through [fromMap] and never sees
    // this; `fromMap`'s own fallback is still `forever`, which is what keeps an
    // upgrade from re-deciding for somebody.
    this.retention = RetentionPolicy.days90,
    this.rawPacketLog = true,
    this.showMarkBar = false,
    this.logMaxBytes = defaultLogMaxBytes,
    // 🔴 design 0080 Q4. See [alertsEnabled] — and note that `fromMap` reads a
    // pre-v22 row as OFF too, so a new install and an upgraded one agree.
    this.alertsEnabled = false,
    this.alertSustainSec = 5,
    this.alertRepeatMin = 15,
    this.alertMaxPerEvent = 3,
  });

  /// Defaults (matches the mockup's initial UI state).
  static const AppSettings defaults = AppSettings();

  AppSettings copyWith({
    bool? autoReconnect,
    int? pollIntervalMs,
    bool? backgroundMonitoring,
    bool? backgroundMonitoringIos,
    bool? keepScreenAwake,
    AppMode? mode,
    AppThemeMode? themeMode,
    AppTextSize? textSize,
    bool? allowLandscape,
    // 🔴 Nullable AND meaningful (null = 不限制) — [clearScanRssiMin] is the
    // only way back to no limit.
    int? scanRssiMin,
    bool clearScanRssiMin = false,
    // 🔴 Nullable AND meaningful (null = 預設) — [clearLinkPace] goes back.
    LinkPace? linkPace,
    bool clearLinkPace = false,
    AppLang? lang,
    TempUnit? tempUnit,
    bool? speedDetection,
    SpeedUnit? speedUnit,
    bool? gMeterEnabled,
    // 🔴 Nullable AND meaningful — see the field. `clearAccentTheme` is the
    // only way back to "never chose".
    String? accentThemeId,
    bool clearAccentTheme = false,
    // 🔴 Nullable AND meaningful for the same reason [homeLayout] is: null says
    // "this mount has never been calibrated", so `copyWith` cannot express
    // going back to it — [clearGCalibration] is how "zero the calibration"
    // does it.
    String? gCalibration,
    bool clearGCalibration = false,
    // 🔴 Nullable AND meaningful, so `copyWith` cannot express "set it back to
    // null" the usual way — [clearHomeLayout] is how "restore defaults" does it.
    String? homeLayout,
    bool clearHomeLayout = false,
    RetentionPolicy? retention,
    bool? rawPacketLog,
    bool? showMarkBar,
    int? logMaxBytes,
    // design 0080 §3.6. No `clearX` flags: all four are non-nullable, so there
    // is no "never answered" state to express — see [alertsEnabled] for why the
    // per-DEVICE thresholds are the opposite case.
    bool? alertsEnabled,
    int? alertSustainSec,
    int? alertRepeatMin,
    int? alertMaxPerEvent,
  }) =>
      AppSettings(
        autoReconnect: autoReconnect ?? this.autoReconnect,
        pollIntervalMs: pollIntervalMs ?? this.pollIntervalMs,
        backgroundMonitoring: backgroundMonitoring ?? this.backgroundMonitoring,
        backgroundMonitoringIos:
            backgroundMonitoringIos ?? this.backgroundMonitoringIos,
        keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
        mode: mode ?? this.mode,
        themeMode: themeMode ?? this.themeMode,
        textSize: textSize ?? this.textSize,
        allowLandscape: allowLandscape ?? this.allowLandscape,
        scanRssiMin:
            clearScanRssiMin ? null : (scanRssiMin ?? this.scanRssiMin),
        linkPace: clearLinkPace ? null : (linkPace ?? this.linkPace),
        accentThemeId: clearAccentTheme
            ? null
            : (accentThemeId ?? this.accentThemeId),
        lang: lang ?? this.lang,
        tempUnit: tempUnit ?? this.tempUnit,
        speedDetection: speedDetection ?? this.speedDetection,
        speedUnit: speedUnit ?? this.speedUnit,
        gMeterEnabled: gMeterEnabled ?? this.gMeterEnabled,
        gCalibration:
            clearGCalibration ? null : (gCalibration ?? this.gCalibration),
        homeLayout: clearHomeLayout ? null : (homeLayout ?? this.homeLayout),
        retention: retention ?? this.retention,
        rawPacketLog: rawPacketLog ?? this.rawPacketLog,
        showMarkBar: showMarkBar ?? this.showMarkBar,
        logMaxBytes: logMaxBytes ?? this.logMaxBytes,
        alertsEnabled: alertsEnabled ?? this.alertsEnabled,
        alertSustainSec: alertSustainSec ?? this.alertSustainSec,
        alertRepeatMin: alertRepeatMin ?? this.alertRepeatMin,
        alertMaxPerEvent: alertMaxPerEvent ?? this.alertMaxPerEvent,
      );

  /// The persisted row.
  ///
  /// 🔴 EVERY column this app owns must appear here. `SettingsRepo.saveSettings`
  /// writes with `ConflictAlgorithm.replace`, which is `INSERT OR REPLACE` —
  /// SQLite DELETEs the whole row and inserts a new one, so a column missing
  /// from this map is silently reset to its DEFAULT (or NULL) the next time the
  /// user changes ANY other setting. A column that is added to the schema but
  /// not to this map therefore does not merely fail to persist; it erases
  /// itself later, at a moment unrelated to whatever wrote it.
  ///
  /// v12 added three columns with no writer. All three now have one:
  /// `home_layout` gained its writer in design 0046, and `g_meter_enabled` /
  /// `g_calibration` gained theirs in design 0045 — in the same change that
  /// started writing them, exactly as this note required. There are no
  /// writer-less columns left; the next one added must arrive with its entry
  /// here. See the v12 note in `app_database.dart`.
  Map<String, Object?> toMap() => {
        'auto_reconnect': autoReconnect ? 1 : 0,
        'poll_interval_ms': pollIntervalMs,
        // Column keeps its original name: it always *was* the screen wakelock,
        // only the Dart field was misnamed. See [keepScreenAwake].
        'background_keep_alive': keepScreenAwake ? 1 : 0,
        'background_monitoring': backgroundMonitoring ? 1 : 0,
        'background_monitoring_ios': backgroundMonitoringIos ? 1 : 0,
        // schema v18. Written even for `personal`: this map is an INSERT OR
        // REPLACE of the whole row (see the warning above), so a column left
        // out here is not "not saved", it is "erased the next time any other
        // setting changes".
        'app_mode': mode.name,
        'theme_mode': themeMode.name,
        // schema v27. Written even for `large`, for the INSERT OR REPLACE
        // reason at the head of this map.
        'text_size': textSize.name,
        // schema v28 (design 0105). Written on every save for the INSERT OR
        // REPLACE reason at the head of this map.
        'allow_landscape': allowLandscape ? 1 : 0,
        // schema v30. NULL = 不限制 — written on every save (NULL included) for
        // the INSERT OR REPLACE reason at the head of this map.
        'scan_rssi_min': scanRssiMin,
        // schema v31. NULL = 預設 — written on every save (NULL included), same
        // INSERT OR REPLACE reason.
        'conn_priority': linkPace?.name,
        // schema v19. NULL when never chosen — the column's own meaning; see
        // the field. Written on every save for the reason stated above: this
        // map REPLACES the row. The `theme:` prefix is added HERE and stripped
        // in `_accentThemeFromMap`, so the field itself stays a bare id and no
        // caller has to remember the wire format.
        'accent_theme': encodeAccentTheme(accentThemeId),
        'lang': lang.name,
        'temp_unit': tempUnit.name,
        'speed_detection': speedDetection ? 1 : 0,
        'speed_unit': speedUnit.name,
        'g_meter_enabled': gMeterEnabled ? 1 : 0,
        // NULL when never calibrated — the column's own meaning, see the field.
        'g_calibration': gCalibration,
        // NULL when never customised — the column's own meaning, see the field.
        'home_layout': homeLayout,
        'retention': retention.name,
        'raw_packet_log': rawPacketLog ? 1 : 0,
        'show_mark_bar': showMarkBar ? 1 : 0,
        'log_max_bytes': logMaxBytes,
        // schema v22 (design 0080). All four written on every save — the
        // INSERT OR REPLACE warning at the head of this map applies to them like
        // everything else, and these are the newest columns, i.e. the ones a
        // future edit is likeliest to forget.
        'alerts_enabled': alertsEnabled ? 1 : 0,
        'alert_sustain_sec': alertSustainSec,
        'alert_repeat_min': alertRepeatMin,
        'alert_max_per_event': alertMaxPerEvent,
      };

  static AppSettings fromMap(Map<String, Object?> m) => AppSettings(
        autoReconnect: (m['auto_reconnect'] as num?)?.toInt() != 0,
        pollIntervalMs: (m['poll_interval_ms'] as num?)?.toInt() ?? 1000,
        keepScreenAwake: (m['background_keep_alive'] as num?)?.toInt() == 1,
        // Pre-v6 rows have no such column (NULL) — those users predate the
        // foreground service, so they get the new default ON rather than OFF.
        backgroundMonitoring:
            (m['background_monitoring'] as num?)?.toInt() != 0,
        // `== 1`, NOT `!= 0`, and the difference is the whole Q4 ruling: a
        // pre-v13 row (NULL) must read OFF, or the upgrade would grant every
        // iOS user background execution they never opted into. Same shape and
        // same reasoning as `speed_detection` below.
        backgroundMonitoringIos:
            (m['background_monitoring_ios'] as num?)?.toInt() == 1,
        mode: _appModeFromMap(m),
        themeMode: _themeModeFromMap(m),
        textSize: _textSizeFromMap(m),
        // A pre-v28 row has no column: off, the portrait lock it always had.
        // Type-checked rather than cast, `_textSizeFromMap`'s rule: a display
        // preference must never be able to stop the app from starting.
        allowLandscape: switch (m['allow_landscape']) {
          final num v => v.toInt() == 1,
          _ => false,
        },
        // A pre-v30 row has no column: no limit, the list it always had. Any
        // value outside the offered choices also reads as no limit — never
        // throws, and never hides a device by accident.
        scanRssiMin: switch (m['scan_rssi_min']) {
          final num v when scanRssiMinOptions.contains(v.toInt()) => v.toInt(),
          _ => null,
        },
        // A pre-v31 row has no column, and an unknown name is not a choice:
        // both read as 預設 (ask nothing), the behaviour of every older build.
        linkPace: LinkPace.values
            .where((e) => e.name == m['conn_priority'])
            .firstOrNull,
        accentThemeId: _accentThemeFromMap(m),
        lang: AppLang.values.firstWhere(
          (e) => e.name == m['lang'],
          orElse: () => AppLang.zhHant,
        ),
        tempUnit: TempUnit.values.firstWhere(
          (e) => e.name == m['temp_unit'],
          orElse: () => TempUnit.celsius,
        ),
        // Pre-v12 rows have no such column (NULL) — and NULL must read as OFF.
        // `!= 0` (the shape used by the two switches above) would turn a
        // missing column into "on", which for this switch means an upgrade
        // silently granting itself a feature the user has never been shown the
        // consent dialog for.
        speedDetection: (m['speed_detection'] as num?)?.toInt() == 1,
        speedUnit: SpeedUnit.values.firstWhere(
          (e) => e.name == m['speed_unit'],
          orElse: () => SpeedUnit.kmh,
        ),
        // Pre-v12 rows have no such column (NULL), and NULL must read as OFF
        // for [speedDetection]'s reason: `!= 0` would let an upgrade grant
        // itself a feature whose consent dialog the user has never seen.
        gMeterEnabled: (m['g_meter_enabled'] as num?)?.toInt() == 1,
        // Empty string normalised to null, as for [homeLayout]. The MATRIX is
        // validated later by `GForceCalibration.decode`, which returns null for
        // anything it cannot vouch for — so an unreadable calibration lands on
        // "not calibrated" rather than on approximate axes.
        gCalibration: switch (m['g_calibration']) {
          final String v when v.isNotEmpty => v,
          _ => null,
        },
        // Pre-v12 rows have no such column; an empty string is normalised to
        // null so "written and then cleared" cannot become a third state the
        // decoder has to think about.
        homeLayout: switch (m['home_layout']) {
          final String v when v.isNotEmpty => v,
          _ => null,
        },
        retention: RetentionPolicy.values.firstWhere(
          (r) => r.name == m['retention'],
          orElse: () => RetentionPolicy.forever,
        ),
        rawPacketLog: (m['raw_packet_log'] as num?)?.toInt() == 1,
        // A pre-v34 row has no column: off, which is the ruling. Type-checked
        // rather than cast, `allowLandscape`'s rule.
        showMarkBar: switch (m['show_mark_bar']) {
          final num v => v.toInt() == 1,
          _ => false,
        },
        logMaxBytes: _normaliseLogMaxBytes((m['log_max_bytes'] as num?)?.toInt()),
        // 🔴 `== 1`, NOT `!= 0`, and it is the same distinction v13 and
        // `speed_detection` turn on: a pre-v22 row has no such column (NULL) and
        // must read OFF. `!= 0` would hand every upgrading phone a notification
        // feature it was never shown a consent screen for — and on iOS the
        // permission that would then be requested is one-shot.
        alertsEnabled: (m['alerts_enabled'] as num?)?.toInt() == 1,
        // Clamped rather than trusted. A stored 0 — from a hand-edited row, or a
        // downgrade past a build that offered a wider range — would make the
        // debounce zero-length, i.e. would turn every single-frame blip into a
        // warning. Absent column falls back to the shipped default.
        alertSustainSec: _clampInt((m['alert_sustain_sec'] as num?)?.toInt(), 5,
            alertSustainMinSec, alertSustainMaxSec),
        alertRepeatMin: _clampInt((m['alert_repeat_min'] as num?)?.toInt(), 15,
            alertRepeatMinMinutes, alertRepeatMaxMinutes),
        alertMaxPerEvent: _clampInt(
            (m['alert_max_per_event'] as num?)?.toInt(), 3,
            alertMaxPerEventMin, alertMaxPerEventMax),
      );

  /// Absent ⇒ [fallback]; present ⇒ pinned into [lo]..[hi].
  ///
  /// Deliberately NOT the `_normaliseLogMaxBytes` shape (membership of a list,
  /// anything else back to the default): these are continuous ranges driven by
  /// steppers, so an out-of-range value has a nearest legal neighbour and
  /// throwing the user's choice away to reach the default would lose more than
  /// it fixes.
  static int _clampInt(int? stored, int fallback, int lo, int hi) =>
      stored == null ? fallback : (stored < lo ? lo : (stored > hi ? hi : stored));

  /// Resolve the app mode from a persisted row (schema v18).
  ///
  /// 🔴 **Three different absences all mean [AppMode.personal], and that is the
  /// contract, not laziness**: the column is missing (pre-v18 row), the column
  /// is NULL (upgraded but never set), or the string is one this build does not
  /// know (a downgrade after a future release adds a third mode). Every one of
  /// them is "this user has not asked for anything unusual", and the only safe
  /// answer to that is the shape of the app they already have.
  ///
  /// **Never throws**, deliberately — same discipline as [_themeModeFromMap]. A
  /// settings decoder that can throw turns one unreadable field into an app
  /// that will not start, and the field it would die on here is cosmetic.
  static AppMode _appModeFromMap(Map<String, Object?> m) {
    final raw = m['app_mode'];
    if (raw is String) {
      for (final e in AppMode.values) {
        if (e.name == raw) return e;
      }
    }
    return AppMode.personal;
  }

  /// Resolve the text size from a persisted row (schema v27).
  ///
  /// Same contract as [_appModeFromMap]: a missing column (pre-v27 row), a
  /// NULL, and a name this build does not know (a downgrade after a future
  /// release adds a third size) all read as [AppTextSize.large] — the size the
  /// user already had. **Never throws**: a cosmetic field must not be able to
  /// stop the app from starting.
  static AppTextSize _textSizeFromMap(Map<String, Object?> m) {
    final raw = m['text_size'];
    if (raw is String) {
      for (final e in AppTextSize.values) {
        if (e.name == raw) return e;
      }
    }
    return AppTextSize.large;
  }

  /// Resolve the accent set's id from a persisted row (schema v19).
  ///
  /// 🔴 **Never throws.** It validates the FORMAT only — a missing column
  /// (pre-v19 row), a NULL, a string without the `theme:` prefix (including
  /// Phase 2's future `custom:2E7DF7/6FD8FF`, which an older build must not
  /// mistake for a set name) and an empty id all read as "no choice".
  ///
  /// 🔑 It deliberately does NOT check the id against the shipping list. That
  /// is `AccentTheme.byId`'s job, and splitting them means an id this build
  /// does not recognise is KEPT rather than erased: a phone downgraded below
  /// the release that added a set, and then upgraded again, finds its choice
  /// still there. A decoder that normalised the unknown value to null would
  /// have spent the setting on the way past, silently. It also keeps this file
  /// from depending on `theme/`.
  ///
  /// ⚠️ What the user SEES in the meantime is amber, with no explanation. That
  /// is the accepted cost of storing the choice rather than the colours —
  /// **so do not withdraw an id that has shipped**; re-tune its colours
  /// instead.
  static String? _accentThemeFromMap(Map<String, Object?> m) {
    final raw = m['accent_theme'];
    if (raw is! String) return null;
    const prefix = 'theme:';
    if (!raw.startsWith(prefix)) return null;
    final id = raw.substring(prefix.length);
    return id.isEmpty ? null : id;
  }

  /// Encode an accent set id for storage. Null in, null out.
  static String? encodeAccentTheme(String? id) =>
      (id == null || id.isEmpty) ? null : 'theme:$id';

  /// Resolve the theme mode from a persisted row.
  ///
  /// Prefers the new `theme_mode` string column. Falls back to migrating the
  /// legacy `dark_theme` bool/int (true → dark, false → light). Defaults to
  /// [AppThemeMode.light] when neither is present.
  static AppThemeMode _themeModeFromMap(Map<String, Object?> m) {
    final raw = m['theme_mode'];
    if (raw is String && raw.isNotEmpty) {
      for (final e in AppThemeMode.values) {
        if (e.name == raw) return e;
      }
    }
    final legacy = m['dark_theme'];
    if (legacy != null) {
      final on = (legacy as num).toInt() != 0;
      return on ? AppThemeMode.dark : AppThemeMode.light;
    }
    return AppThemeMode.light;
  }

  /// Map a stored budget onto one the UI can display. Legacy rows — 5 MB (the
  /// pre-2026-07-29 default) and 20 MB (offered until 2026-08-11) — land on
  /// the new default rather than leaving the segmented control blank.
  static int _normaliseLogMaxBytes(int? stored) =>
      logMaxBytesOptions.contains(stored) ? stored! : defaultLogMaxBytes;
}
