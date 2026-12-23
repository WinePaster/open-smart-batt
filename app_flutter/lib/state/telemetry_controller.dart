/// OpenSmartBatt — telemetry controller (mockup dashboard + history).
///
/// Subscribes to [BleService]'s decoded telemetry stream, exposes the latest
/// [TelemetrySample] plus derived gauge/readout values, drives history
/// auto-logging (gated by `AppSettings.autoLog`, throttled to the poll
/// interval) and the optional raw-packet diagnostics log (gated by
/// `AppSettings.rawPacketLog`, DEFAULT OFF, byte-budget-capped).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ble/ble.dart';
import '../data/data.dart';
import '../demo/demo.dart';
import '../models/models.dart';
import 'card_telemetry.dart';
import 'device_live_source.dart' show PackReadings;
import 'live_trend_buffer.dart';
import 'session_context.dart';
import 'settings_controller.dart';
import 'accel_estimator.dart';
import 'g_force_controller.dart';
import 'speed_estimator.dart';
import 'telemetry_health.dart';

/// One SECOND of samples being accumulated for ONE unit — design 0061 T1
/// (FB-71).
///
/// 🔴 **It was a minute until 2026-08-14, and the reason it is not any more is
/// a measurement.** A 2026-08-03 field capture holds 75 seconds in which the
/// current ran from −29 A to +8 A; the 144 samples of that minute folded into
/// one CSV row reading **−0.31 A**. The electric-assist surge the owner wanted
/// to see had, in the history, never happened. Averaging is not lossy at the
/// edges here — it deletes the event outright.
///
/// ⚠️ A second is still an AGGREGATE, deliberately. Telemetry arrives at about
/// 4.7–4.8 Hz, so this folds ~5 snapshots per row rather than storing each one:
/// per-sample storage was ruled out (design 0061 §5.3) on the strength of the
/// paragraph below, and because 4.8 Hz is OUR POLLING RATE, not the device's
/// sampling rate — the 2nd and 3rd reading of a second very likely carry no new
/// information.
///
/// 🔴 **The 900× record, kept verbatim because it is now load-bearing
/// evidence.** Held per device rather than as a single set of fields, because
/// the single set degrades SILENTLY. The old code closed the bucket whenever
/// the recording unit changed mid-window — correct with one link, and correct
/// for the reason stated there (a row must never mix two units' readings). But
/// the moment samples from two units interleave, "the unit changed" is true on
/// nearly every sample, so nearly every sample flushes its own row: one row per
/// window per unit becomes one row per SAMPLE. The controller's own note on
/// [nSamples] puts a full minute near 900, so that is roughly a 900× write
/// amplification — with no error, no exception and nothing on screen. The only
/// thing that would have said so is the `samples` column reading 1 on every
/// row.
class _SecondBucket {
  /// Start of the second this bucket is accumulating.
  DateTime? second;
  TelemetrySample? last;
  double sPvlt = 0, sSvlt = 0, sTemp = 0, sCur = 0;
  int nPvlt = 0, nSvlt = 0, nTemp = 0, nCur = 0;

  /// The PHONE's speed and acceleration for this minute (design 0042 / 0044).
  ///
  /// Two more running sums, NOT a new bucket and NOT a new row: the 900×
  /// write-amplification failure this class documents came from flushing a row
  /// per sample, and nothing here changes when a row is written.
  ///
  /// 🔑 Every open bucket receives the SAME value each time one arrives — one
  /// phone, N units — so two units connected through the same minute produce
  /// two rows carrying an identical speed. That is deliberate and is the reason
  /// the column is documented as describing the phone: summing it across
  /// devices counts one journey twice.
  double sSpeed = 0, sAccel = 0;
  int nSpeed = 0, nAccel = 0;

  /// The phone's longitudinal / lateral G for this minute (design 0045 §3.7),
  /// on exactly the same terms as the two above.
  ///
  /// 🔑 SIGNED sums, so a minute of accelerating and braking averages towards
  /// zero and a minute of alternating corners does too. That is a known cost of
  /// putting a second-scale quantity in a minute-scale table and it is
  /// deliberate — the alternative (an absolute-value or peak column) would
  /// record a number the rider never saw, which design 0034 §8's evidence chain
  /// forbids. `g_lat` is still the only column in this table that can see
  /// cornering at all, which is why design 0045 Q4 wanted it.
  double sGLong = 0, sGLat = 0;
  int nGLong = 0, nGLat = 0;

  /// How many telemetry snapshots this window has folded in.
  ///
  /// Counted per snapshot, not per field, so it answers one question honestly:
  /// how much data is behind this row.
  ///
  /// 🔴 **Its magnitude changed on 2026-08-14 and nothing warns you.** A full
  /// SECOND lands near 5 (telemetry arrives at ~4.7–4.8 Hz); a full minute used
  /// to land near 900. Rows recorded before FB-71 still carry the old
  /// magnitude, and a per-minute export sums the new ones back to ~300 — three
  /// different scales in one column, told apart only by `bucket_s` and the
  /// export's `resolution:` lines. Anything that treats this as a per-minute
  /// count (`docs/feedback-index/conventions.md`, `tools/fb.py`) has to be
  /// updated in the same release, because a wrong reading here produces no
  /// error at all.
  int nSamples = 0;

  bool get isOpen => second != null && last != null;
}

/// Telemetry freshness for ONE unit.
///
/// Per device because a stall is a statement about a specific link: with one
/// shared timestamp, any unit still sending would keep every other unit's
/// readouts looking live while they were frozen — which is precisely the
/// failure this detector was built to stop the dashboard doing.
class _StallWatch {
  DateTime? lastSampleAt;
  bool stalled = false;

  /// Frames actually decoded for this unit since its link came up.
  ///
  /// [lastSampleAt] cannot answer "has anything arrived?" — it is SEEDED at
  /// `ready` to give the first frame a grace period, so it is non-null from the
  /// moment a link opens whether or not the unit has said a word. That
  /// conflation is what let FB-20 be misread: a power bank whose writes take
  /// 4-5 s trips the write timeout while streaming 0x19/0x20/0x21/0x37 at
  /// 1.3-1.65 Hz, and nothing in the freshness state could tell that apart from
  /// a link that had gone silent.
  int samples = 0;
}

/// Latest telemetry + derived values for the dashboard, plus history/log I/O.
/// Where decoded frames go to be judged against the user's warning thresholds
/// (design 0080 §3.3, P3).
///
/// An interface rather than a direct dependency on `AlertController`, for the
/// reason [TelemetryHealth] exists one file away: this controller must not
/// learn what an alert IS. It publishes frames and link loss; whether that
/// becomes a state machine, a banner or a notification is somebody else's
/// subject, and a test that cares about history rows should not have to
/// construct an evaluator to get one.
///
/// 🔴 It is fed from INSIDE `_onTelemetry`, after design 0078's
/// session-attribution guard, and not from a second subscription to
/// `BleService.telemetry`. A second listener would see the frames that guard
/// drops — a previous link's unit still sending while its teardown finishes —
/// and would judge them against the NEW unit's limits.
abstract class TelemetryAlertSink {
  /// One decoded frame, attributed to the unit the session is recording.
  void onSample(String? deviceId, TelemetrySample sample);

  /// [deviceId]'s link dropped: forget that unit's machines, and say nothing
  /// (§3.3.2).
  ///
  /// 🔴 **One unit, never "everyone".** With several links alive (design 0103,
  /// on by default) a link ending is a fact about THAT unit only: the primary
  /// dropping says nothing about a secondary that is still sending, and a
  /// secondary dropping is a connection ending just as much as the primary's
  /// is. This used to take no argument and clear every unit on a PRIMARY drop
  /// alone, which cost a still-connected secondary its event and its session
  /// silence, and let a reconnected secondary inherit a spent budget
  /// (2026-12-24 review). Called for the primary from [_onLinkState] and for a
  /// secondary from [secondaryLinkLost].
  void onLinkLost(String deviceId);
}

class TelemetryController extends ChangeNotifier
    implements TelemetryHealth, CardTelemetry, PackReadings {
  TelemetryController(
    this._ble, {
    required SettingsController settings,
    required HistoryRepo history,
    required LogRepo logs,
    SessionContext? session,
    Duration? stallThreshold,
    Duration? stallCheckInterval,
    String? appBuild,
    PendingWrites? pending,
  }) {
    _settings = settings;
    _history = history;
    _logs = logs;
    _pending = pending ?? PendingWrites();
    _session = session ?? SessionContext();
    _appBuild = appBuild;
    _stallThreshold = stallThreshold ?? BleService.telemetryStallThreshold;
    _stallCheckInterval = stallCheckInterval ?? const Duration(seconds: 2);
    _sample = TelemetrySample.empty();
    _telemetrySub = _ble.telemetry.listen(_onTelemetry);
    _packetSub = _ble.packets.listen(_onPacket);
    _linkSub = _ble.linkState.listen(_onLinkState);
  }

  final BleService _ble;

  /// Build that is RECORDING, stamped on every row — not the build that later
  /// exports it. A log accumulates across app versions, so without this a
  /// missing register cannot be told apart from a bug in the build that
  /// recorded it. Null in tests and on hosts where the plugin channel is
  /// unavailable.
  String? _appBuild;

  late final SettingsController _settings;
  late final HistoryRepo _history;
  late final LogRepo _logs;

  /// In-flight history/log writes, so teardown can wait for them before the
  /// database closes. See [PendingWrites] for the race this closes.
  late final PendingWrites _pending;

  /// The tracker, so a composition root can drain it (see `AppServices`).
  PendingWrites get pendingWrites => _pending;

  /// Which unit/connection recorded rows belong to. Shared with
  /// [ConnectionController] rather than derived here, so the two writers of the
  /// same tables can never disagree about whose data a row is; see
  /// [SessionContext].
  late final SessionContext _session;

  /// design 0080 P3's hook, or null on a build/test that never wired one.
  TelemetryAlertSink? _alerts;

  /// Route decoded frames to the alert layer. Called once by the composition
  /// root, for the reason `bindTelemetryHealth` is: it is the only place both
  /// objects exist, and neither has to learn about the other's domain to be
  /// tested on its own.
  void bindAlerts(TelemetryAlertSink sink) => _alerts = sink;

  /// The unit the PRIMARY link is up for, as last seen while it was up; null
  /// once its `disconnected` has been handled.
  ///
  /// 🔑 Captured, not read at the drop. `ConnectionController` subscribes to
  /// the same link stream first and closes the session in its own
  /// `disconnected` handler, so by the time [_onLinkState] runs
  /// `_session.deviceId` is already null — and "whatever is current at the
  /// drop" is not the question anyway: the question is whose connection just
  /// ended (2026-12-24 review).
  String? _primaryLinkDeviceId;

  /// Record [deviceId] as the primary link's unit. A different unit replacing
  /// it without a `disconnected` in between still ends the first one's
  /// connection, so that one is reset here rather than left with a live
  /// episode nobody will close.
  void _notePrimaryLinkDevice(String? deviceId) {
    if (deviceId == null) return;
    final prev = _primaryLinkDeviceId;
    if (prev != null && prev != deviceId) _alerts?.onLinkLost(prev);
    _primaryLinkDeviceId = deviceId;
  }

  StreamSubscription<TelemetrySample>? _telemetrySub;
  StreamSubscription<BlePacketEvent>? _packetSub;
  StreamSubscription<BleLinkState>? _linkSub;

  late TelemetrySample _sample;

  // ---- raw sample + capability gating -----------------------------------

  /// Latest accumulated telemetry snapshot.
  @override
  TelemetrySample get sample => _sample;

  /// Last few minutes of samples, for the dashboard's chart mode.
  ///
  /// Fed here rather than from its own stream subscription so it sees exactly
  /// what the readouts see — one source, one ordering. It is memory-only and is
  /// cleared whenever the link drops (see [_onLinkState]).
  @override
  LiveTrendBuffer get trend => _trend;
  final LiveTrendBuffer _trend = LiveTrendBuffer();

  /// True once any meaningful register has been decoded.
  bool get hasData =>
      _sample.pvlt != null ||
      _sample.svlt != null ||
      _sample.temperatureC != null ||
      _sample.current != null;

  // NOTE: product class + capabilities are intentionally NOT exposed here.
  // "Which class is this unit" has exactly one source of truth, and it lives on
  // [ConnectionController] (the pack-class resolver), which drives routing,
  // persistence AND capability gating together. Deriving the class a second
  // time from this controller's raw sample would let the two disagree — and the
  // visible result of that is a dashboard whose layout and whose controls
  // belong to different products.

  // ---- derived gauge / readout values -----------------------------------

  /// Primary voltage PVLT (V).
  @override
  double? get pvlt => _sample.pvlt;

  /// Gauge fill fraction 0..1 over the 8–16 V display range.
  double get gaugeFraction => _sample.pvltGaugeFraction;

  /// Gauge tick index 0..28 (selector 0x19).
  int? get gaugeIndex => _sample.pvltGaugeIndex;

  /// Secondary voltage SVLT (V).
  @override
  double? get svlt => _sample.svlt;

  /// Main current (A).
  @override
  double? get current => _sample.current;

  /// Per-cell DVOL voltages (V), or null until decoded.
  @override
  List<double>? get dvol => _sample.dvol;

  /// True when DVOL frames are arriving but VADJ (scaling) is not yet known, so
  /// per-cell voltages are shown as pending rather than a bogus value.
  @override
  bool get dvolPending => _sample.dvolPending;

  /// Capacity / SOH bucket (icon level; semantics heuristic).
  @override
  int? get sohBucket => _sample.sohBucket;

  /// Device-reported state-of-charge percent (0..100), selector 0x96 b6.
  @override
  int? get socPercent => _sample.socPercent;

  // ---- power-bank USB port / protocol (0x4B b7, design 0035) --------------
  // Decoded but not yet read by any view (Phase 0 changes no pixels). The
  // energy-path row (Phase 1+) consumes these; the §4.8 feedback hook records
  // [portFlagsRaw] alongside a user's port tag. bit0/bit4 never surface here.

  /// USB port from 0x4B b7 bit1 (Type-C cable/CC); never Type-A. Null until seen.
  @override
  UsbPort? get usbPort => _sample.usbPort;

  /// Boost rail off (b7 == 0x00). Null until b7 is seen.
  @override
  bool? get isRailOff => _sample.isRailOff;

  /// Boost rail actively outputting (b7 bit2). Null until b7 is seen.
  bool? get isOutputActive => _sample.isOutputActive;

  /// PD input negotiated (b7 bit3, one-way). Null until b7 is seen.
  @override
  bool? get isPdIn => _sample.isPdIn;

  /// A **non-5 V output contract** (b7 bit5) — narrowed from "PD output" on
  /// 2026-09-04; the protocol itself was never observed, only the voltage. See
  /// [TelemetrySample.isPdOut]. Null until b7 is seen.
  @override
  bool? get isPdOut => _sample.isPdOut;

  /// Raw 0x4B b7 flag byte — for the design 0035 §4.8 feedback hook only; never
  /// shown to a user. Null until b7 is seen.
  @override
  int? get portFlagsRaw => _sample.portFlagsRaw;

  /// Reported mode/status code (selector 0x23).
  @override
  int? get mode => _sample.mode;

  /// Raw TWF byte (selector 0x20) — read only through
  /// [lowVoltageProtectionActive] (design 0111).
  @override
  int? get twfRaw => _sample.twfRaw;

  /// Raw function-flag register (selector 0x3A), or null until one arrives.
  ///
  /// 🔴 Class-specific. Read it only through [CapacitorFunctionFlags] and only
  /// for a unit positively read as a super-capacitor — see
  /// [TelemetrySample.funcFlagsRaw].
  int? get funcFlagsRaw => _sample.funcFlagsRaw;



  /// Battery serial (selector 0x26, tail only).
  @override
  String? get serial => _sample.serial;

  /// Full product serial = dealer code (0x27) + product serial (0x26); null
  /// until both arrive (connect burst). See [TelemetrySample.fullSerial].
  @override
  String? get fullSerial => _sample.fullSerial;
  @override
  String? get dealerCode => _sample.dealerCode;

  /// The device's own BLE address (selector 0x38), as an upper-case
  /// colon-separated MAC — the stable cross-platform identity (design 0027
  /// §3.2). NULL until a 0x38 frame arrives. Raw personal data: never exported
  /// as-is, only as its [shortDeviceHash].
  String? get mac => _sample.mac;

  // 🔵 **`warnOv` / `warnUv` / `warnOt` getters removed 2026-11-09 (design
  // 0098).** `0x2B` is the unit's protection setting and must not reach any
  // screen; without these getters no widget can read it by accident. The
  // decoded values still live on `TelemetrySample` for the protocol tests.

  /// Raw temperature (°C).
  @override
  int? get temperatureC => _sample.temperatureC;

  /// Temperature converted to the user's chosen display unit.
  ///
  /// The arithmetic is [displayTemperature]'s rather than inline, so the home
  /// editor's [StaticCardTelemetry] cannot render a different Fahrenheit
  /// number from the one a real card would (design 0051 §5).
  @override
  double? get temperatureDisplay =>
      displayTemperature(_sample.temperatureC, _settings.tempUnit);

  /// Display suffix for temperature (°C / °F).
  @override
  String get temperatureUnitLabel =>
      temperatureUnitLabelOf(_settings.tempUnit);

  // ---- history / log I/O (History + Settings screens) -------------------

  /// Unit currently being recorded (null when disconnected) — the default
  /// scope for a "this device only" export.
  String? get recordingDeviceId => _session.deviceId;

  /// Current connection counter (null when disconnected).
  int? get recordingSessionId => _session.sessionId;

  /// Telemetry history, newest-first. [deviceId] scopes to one unit; null means
  /// every unit (including rows recorded before device attribution existed).
  Future<List<TelemetrySample>> history({
    DateTime? since,
    int? limit,
    String? deviceId,
  }) =>
      _history.querySamples(since: since, limit: limit, deviceId: deviceId);

  /// History rows paired with the unit each was recorded against, so a caller
  /// can resolve a row's product class (see
  /// [HistoryRepo.querySamplesWithDevice]).
  ///
  /// ⚠️ **The History screen no longer reads this** — since design 0061 T3a its
  /// list is [historyListBuckets], one entry per minute rather than one per
  /// stored row. This returns RAW STORED ROWS, which at second resolution is a
  /// different and much larger thing; anything rendering it as "the records"
  /// would be back to the 16-minute list T3a exists to prevent.
  ///
  /// Attributed rows only — see [historyStats] for why the History screen
  /// queries all fix this.
  Future<List<({TelemetrySample sample, String? deviceId})>> historyWithDevice({
    DateTime? since,
    int? limit,
    String? deviceId,
  }) =>
      _history.querySamplesWithDevice(
          since: since, limit: limit, deviceId: deviceId, attributedOnly: true);

  /// The History LIST, aggregated into [bucketMs]-wide display windows
  /// (design 0061 T3a). [limit] caps WINDOWS, not stored rows.
  ///
  /// Attributed rows only, for [historyStats]' reason.
  ///
  /// 🔵 [until] passed through by design 0083 S1. [HistoryRepo.queryListBuckets]
  /// has taken one since design 0074 — this layer simply never offered it, so
  /// the list was the one surface that COULD have been bounded and was not.
  /// ⚠️ It composes with [limit], which keeps the NEWEST windows: bounded
  /// above, "newest" means newest inside the range, not newest in the table.
  Future<List<HistoryListRow>> historyListBuckets({
    DateTime? since,
    DateTime? until,
    required int bucketMs,
    int? limit,
    String? deviceId,
  }) =>
      _history.queryListBuckets(
          since: since,
          until: until,
          bucketMs: bucketMs,
          limit: limit,
          deviceId: deviceId,
          attributedOnly: true);

  /// How recent a window has to be for the drill-down to force a commit first
  /// — design 0074 §3.5, Q7 ruled 2026-08-19.
  ///
  /// 🔑 The number is not arbitrary: it is [_historyBufferCap] expressed as
  /// time (600 rows = ten minutes of one unit's seconds), i.e. the oldest a
  /// buffered row can be while the buffer still holds it. Anything older than
  /// this cannot be waiting in memory, so flushing for it would buy nothing and
  /// cost a transaction — and a user drilling into last Tuesday would pay it on
  /// every tap.
  static const Duration drillFlushHorizon = Duration(minutes: 10);

  /// The seconds inside one History-list window — design 0074 (FB-90).
  ///
  /// Attributed rows only, for [historyStats]' reason: the list this opens from
  /// shows attributed rows only (design 0043 §3.2), so a drill-down that did
  /// not would show seconds belonging to nothing the screen above it can name.
  ///
  /// Flushes the write buffer first, but only for a window inside
  /// [drillFlushHorizon] — see there.
  Future<List<HistoryListRow>> historySecondsInWindow({
    required DateTime from,
    int windowMs = 60000,
    String? deviceId,
  }) async {
    // Measured from the window's END, not its start: the minute in progress is
    // exactly the one whose last seconds are still in the buffer, and measuring
    // from its start would put it a whole window closer to the horizon than it
    // is.
    final end = from.add(Duration(milliseconds: windowMs));
    if (DateTime.now().difference(end) < drillFlushHorizon) {
      await flushHistoryForExport();
    }
    return _history.querySecondsInWindow(
      from: from,
      windowMs: windowMs,
      deviceId: deviceId,
      attributedOnly: true,
    );
  }

  /// Stored sample count, unattributed rows included. [historyAttributedCount]
  /// is the one the History screen reports.
  Future<int> historyCount() => _history.count();

  /// Rows the History screen is able to show — every row that carries a device.
  ///
  /// Shown in the screen's footer instead of [historyCount] so the total agrees
  /// with the chart, the stats and the list above it (design 0043 §3.2). A
  /// footer counting rows the screen refuses to display would be the one place
  /// the user could see that something exists, with no way to reach it.
  Future<int> historyAttributedCount() => _history.countAttributed();

  /// The units history holds rows for — the History screen's device picker.
  ///
  /// See [HistoryRepo.deviceGroups]: sourced from history itself rather than
  /// from the saved device list, which is neither a superset nor a subset of it.
  Future<List<({String deviceId, int count, DateTime lastAt})>>
      historyDeviceGroups() => _history.deviceGroups();

  /// Bucketed trend for the chart (DB-side aggregation).
  ///
  /// FB-38: [deviceId] must match whatever the list is showing. A chart and a
  /// list disagreeing about which unit they cover is worse than neither being
  /// filtered.
  /// 🔵 [until] added by design 0081 S3 — the landscape chart asks for a
  /// window, not "everything since". Null keeps the historical behaviour.
  Future<List<HistoryBucket>> historyBuckets(
          {DateTime? since,
          DateTime? until,
          required int bucketMs,
          String? deviceId}) =>
      _history.queryBuckets(
          since: since,
          until: until,
          bucketMs: bucketMs,
          deviceId: deviceId,
          attributedOnly: true);

  /// Range-wide min/max/avg stats over raw rows.
  ///
  /// Attributed rows only, and not optionally so. These three methods
  /// ([historyStats], [historyBuckets], [historyWithDevice]) are the History
  /// screen's entire view of the table, and design 0043 §3.2 puts rows with no
  /// device outside that view. Fixing it here rather than passing a flag down
  /// from the screen keeps the rule in one place and keeps it away from
  /// [exportHistoryCsv], which must go on including those rows.
  ///
  /// 🔵 [until] passed through by design 0083 S1 — see [HistoryRepo.aggregate]
  /// for why this one matters more than it looks: the chart's bucket width is
  /// derived from the stats' own extremes.
  Future<HistoryStats> historyStats(
          {DateTime? since, DateTime? until, String? deviceId}) =>
      _history.aggregate(
          since: since,
          until: until,
          deviceId: deviceId,
          attributedOnly: true);

  /// The FULL span this unit has rows for, ignoring any selected range.
  ///
  /// 🔵 **A fourth question, added by design 0083 S3 — deliberately not part of
  /// [loadHistorySlice].** The three in there answer "what is in the selected
  /// range"; this one answers "what is there to select from", which is what the
  /// date picker's first/last day and the calendar button's enabled state need.
  /// Folding it into the slice would make every range change pay for it.
  ///
  /// 🔑 It goes straight to [HistoryRepo.aggregate] rather than through
  /// [historyStats] so that the surfaces' "the three queries run exactly once"
  /// invariant keeps counting the three it is about
  /// (`device_history_tab_test.dart` T79-S0). Callers issue this ONCE PER UNIT,
  /// not per range.
  ///
  /// Attributed rows only, for [historyStats]' reason.
  Future<HistoryStats> historyExtent({String? deviceId}) =>
      _history.aggregate(deviceId: deviceId, attributedOnly: true);

  /// Rows in range that were recorded before the unit was identified.
  ///
  /// The export header's, not the screen's — see
  /// [HistoryRepo.countUnattributed].
  Future<int> historyUnattributedCount({DateTime? since, DateTime? until}) =>
      _history.countUnattributed(since: since, until: until);

  /// CSV export of matching history rows, streamed into [file] and returning
  /// how many DATA rows were written.
  ///
  /// [labelFor] renders the human-readable `device` column; the caller supplies
  /// it because the alias/serial lookup lives in the device layer. [header]
  /// carries the `#`-prefixed provenance preamble — which build, which
  /// platform, which scope — so the file can be read years later without
  /// anyone having to remember where it came from; see
  /// [HistoryRepo.exportCsvToFile] for why the returned row count — not the
  /// text — decides "nothing to export", and for why there is no row limit to
  /// pass down (design 0030 T4c / FB-59).
  /// [granularity] chooses what a row of the file is (design 0061 T4d) —
  /// per-minute averages (the default, and what every export produced before
  /// FB-71) or the stored rows themselves.
  Future<int> exportHistoryCsvToFile(
    File file, {
    DateTime? since,
    DateTime? until,
    String? deviceId,
    String Function(String? deviceId)? labelFor,
    ProductClass Function(String? deviceId)? classFor,
    List<String> header = const [],
    HistoryGranularity granularity = HistoryGranularity.minute,
  }) =>
      _history.exportCsvToFile(
        file,
        since: since,
        until: until,
        deviceId: deviceId,
        labelFor: labelFor,
        classFor: classFor,
        header: header,
        granularity: granularity,
      );

  /// How many rows an export of this scope would write — the export sheet's
  /// size estimate (design 0061 T4c).
  Future<int> countExportRows({
    DateTime? since,
    DateTime? until,
    String? deviceId,
    required HistoryGranularity granularity,
  }) =>
      _history.countExportRows(
          since: since,
          until: until,
          deviceId: deviceId,
          granularity: granularity);

  /// The stored granularities an export of this scope would touch, for the
  /// preamble's `resolution: contains=` line. Empty means "no rows at all",
  /// which the caller must NOT collapse into a default (design 0061 §3.2.3).
  Future<List<int>> historyBucketWidths(
          {DateTime? since, DateTime? until, String? deviceId}) =>
      _history.distinctBucketWidths(
          since: since, until: until, deviceId: deviceId);

  /// Land everything still in flight, then wait for it — call this immediately
  /// before an export reads the table (design 0061 T7b).
  ///
  /// 🔵 **design 0074 §3.5 gave it a second caller**, the History list's
  /// drill-down ([historySecondsInWindow]). The name still says "export"
  /// because that is the obligation it was created for and the one design 0061
  /// pins; what both callers share is the reason — the user is looking at this
  /// data right now, so the last ten seconds may not sit in a buffer.
  ///
  /// 🔴 A NEW obligation, not a tidy-up. Since T7a a recorded second can sit in
  /// a batch buffer for ~10 seconds, and the moment the user taps "export" is
  /// precisely the moment they care most about the last ten seconds. Without
  /// this the file would end just short of whatever they were trying to show
  /// us, and nothing in it would say so.
  Future<void> flushHistoryForExport() async {
    flushPendingHistory();
    // Bounded by [PendingWrites.defaultTimeout]: an export must not hang
    // because a write wedged.
    await _pending.drain();
  }

  /// Clear all history.
  Future<void> clearHistory() => _history.clearHistory();

  /// Diagnostic log entries, newest-first.
  Future<List<LogEntry>> logEntries({int? limit, String? deviceId}) =>
      _logs.queryLog(limit: limit, deviceId: deviceId);

  /// Diagnostic log as a `.log` text blob, optionally scoped to one unit and/or
  /// one connection, with an optional `#`-prefixed header. The header is
  /// comment syntax the per-line format already ignores, so it costs existing
  /// readers nothing while telling whoever receives the file which unit, which
  /// build and how many connections it covers.
  Future<String> exportLog({
    String? deviceId,
    int? sessionId,
    List<String> header = const [],
    String Function(String? deviceId)? labelFor,
  }) =>
      _logs.exportLog(
        deviceId: deviceId,
        sessionId: sessionId,
        header: header,
        labelFor: labelFor,
      );

  /// [exportLog] streamed into [sink] page by page (see [LogRepo.exportLogTo]);
  /// returns the number of lines written.
  Future<int> exportLogTo(
    StringSink sink, {
    String? deviceId,
    int? sessionId,
    List<String> header = const [],
    String Function(String? deviceId)? labelFor,
  }) =>
      _logs.exportLogTo(
        sink,
        deviceId: deviceId,
        sessionId: sessionId,
        header: header,
        labelFor: labelFor,
      );

  /// How many distinct connections the log holds for a scope (header line).
  Future<int> logSessionCount({String? deviceId}) =>
      _logs.sessionCount(deviceId: deviceId);

  /// Distinct attributed device ids present in the diagnostic log — the units an
  /// all-devices export actually touches (design 0027 §3.1 `# devices:` block).
  Future<List<String>> logDistinctDeviceIds() => _logs.distinctDeviceIds();

  /// Approximate diagnostic-log size (bytes).
  Future<int> logApproxBytes() => _logs.approxBytes();

  /// Clear the diagnostic log.
  Future<void> clearLog() => _logs.clearLog();

  // ---- stream handlers --------------------------------------------------

  // ---- stall detection ---------------------------------------------------
  // A stall is NOT a disconnect: on Android the link stays ready while the OS
  // suspends the app, so RX and TX both stop for minutes and then flush a
  // backlog (evidenced twice in a 2026-07-27 field capture). During that window
  // the dashboard kept showing the last values with no hint they were frozen.

  /// Freshness per unit, keyed by the recording device id. The null key is the
  /// unattributed case (telemetry arriving before any session opened) — a real
  /// key, not an absence, so those samples keep the behaviour they had.
  final Map<String?, _StallWatch> _stalls = <String?, _StallWatch>{};
  Timer? _stallTimer;

  /// Injectable so tests can exercise the real transition in milliseconds
  /// instead of waiting out the field threshold.
  late final Duration _stallThreshold;
  late final Duration _stallCheckInterval;

  _StallWatch _watchFor(String? deviceId) =>
      _stalls.putIfAbsent(deviceId, _StallWatch.new);

  /// True when the link reports ready but no telemetry has arrived for
  /// [BleService.telemetryStallThreshold] — the readouts on screen are stale.
  ///
  /// Reports the unit currently being recorded, which is the one the dashboard
  /// is showing. With a single link that is the only watch there is.
  @override
  bool get telemetryStalled => _stalls[_session.deviceId]?.stalled ?? false;

  /// Whether the unit being recorded has produced at least one frame on this
  /// connection. False from `ready` until the first one actually lands.
  @override
  bool get hasTelemetry => (_stalls[_session.deviceId]?.samples ?? 0) > 0;

  /// Age of the newest telemetry, or null before the first frame.
  Duration? get telemetryAge => _ageOf(_session.deviceId);

  /// See [TelemetryHealth.lastTelemetryAt] for why this is only meaningful
  /// once [hasTelemetry] is true.
  @override
  DateTime? get lastTelemetryAt => _stalls[_session.deviceId]?.lastSampleAt;

  /// Is this frame from the unit currently being recorded?
  ///
  /// 🔴 FB-88 / design 0078. The same gate as
  /// `ConnectionController._sampleIsFromCurrentLink`, against this class's own
  /// notion of "current": while a previous link is still tearing down it keeps
  /// sending, and a frame from the OLD unit landing after the new one's session
  /// has begun would freshen the new unit's stall watch, feed the new unit's
  /// trend, and be folded into the new unit's history second — three readings
  /// of one unit recorded as another's.
  ///
  /// Both "cannot tell" cases let the frame through, exactly as they do in the
  /// controller:
  ///
  /// * **G2 — the sample carries no id.** Test doubles build samples by hand;
  ///   dropping them here would break those suites in behaviour rather than at
  ///   compile time. The real transport always stamps (`ble_service.dart`).
  /// * **G3 — no session is open.** Nothing to compare with, and `_maybeAutoLog`
  ///   already refuses to record a row with no device (design 0043 §3.1), so
  ///   nothing is filed under a guess either way.
  ///
  /// ⚠️ This does NOT change attribution — see the note in [_onTelemetry]. It
  /// only removes frames that were never this session's to begin with.
  bool _sampleIsFromCurrentSession(TelemetrySample s) {
    final from = s.deviceId;
    if (from == null) return true; // G2
    final current = _session.deviceId;
    if (current == null) return true; // G3
    return from == current;
  }

  Duration? _ageOf(String? deviceId) {
    final at = _stalls[deviceId]?.lastSampleAt;
    return at == null ? null : DateTime.now().difference(at);
  }

  /// Re-evaluate every unit being watched, not just the visible one: a unit
  /// whose frames stopped has stalled whether or not it is the one on screen,
  /// and a watch that is only updated while visible would report the moment it
  /// came back into view rather than the moment it froze.
  void _evaluateStall() {
    var changed = false;
    for (final entry in _stalls.entries) {
      final age = _ageOf(entry.key);
      final next = age != null && age > _stallThreshold;
      if (next == entry.value.stalled) continue;
      entry.value.stalled = next;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void _onTelemetry(TelemetrySample s) {
    // 🔴 FB-88 / design 0078 (G1), first line for the same reason it is first
    // in `ConnectionController._onTelemetrySample`: everything below reads the
    // frame as the CURRENT unit's, starting with `_sample`, which is what the
    // dashboard renders.
    if (!_sampleIsFromCurrentSession(s)) return;
    _sample = s;
    // Attribution is the recording SESSION, not the frame's own id — and that
    // is deliberately unchanged by design 0078 (Q6): today at most one link is
    // alive, so the two agree, and re-pointing attribution at the new field
    // would be a behaviour change with no defect behind it. It also keeps this
    // reading the same source as the history row about to be written, so a
    // sample cannot be counted against one unit and stored under another.
    // design 0046 deliverable 2 (several live links) is what makes the two
    // diverge; that is where the attribution question belongs.
    final watch = _watchFor(_session.deviceId);
    watch.lastSampleAt = DateTime.now();
    watch.samples++;
    _trend.add(s);
    if (watch.stalled) {
      watch.stalled = false; // recovered
    }
    notifyListeners();
    _maybeAutoLog(s, _session.deviceId);
    // design 0080 P3 — LAST, and after the guard at the top of this method.
    //
    // Last because everything above is what the app already promised to do
    // with a frame: an exception escaping the alert layer must not be able to
    // cost the dashboard its reading or the history its row. Inside this method
    // rather than on its own subscription because the session gate at line one
    // is the only thing standing between "this unit's limits" and "the unit
    // that is still tearing down" (design 0078 / FB-88).
    //
    // Attribution is the recording SESSION for the reason stated above — the
    // same id the history row about to be written carries — so a reading can
    // never be judged against one unit's thresholds and filed under another's.
    // The same id is what the drop will reset — see [_primaryLinkDeviceId].
    _notePrimaryLinkDevice(_session.deviceId);
    _alerts?.onSample(_session.deviceId, s);
  }

  // ---- per-second aggregation (design 0061 T1) ---------------------------
  // History stores ONE averaged row per SECOND PER UNIT (not every poll):
  // accumulate each second's samples, then flush the average on
  // second-rollover/disconnect. Rows go through a batched writer — see
  // [_enqueueHistoryWrite] — because sixty transactions a minute is not a
  // thing this app is allowed to do.

  /// Open buckets keyed by the unit that owns them. The key is captured when
  /// the bucket opens, NOT when it flushes: a flush triggered by a disconnect
  /// (or after the next unit connects) would otherwise file the minute under
  /// the wrong device — or under none at all.
  ///
  /// The key stays nullable although [_maybeAutoLog] no longer opens a bucket
  /// without a device (design 0043 §3.1): the flush paths are shared with code
  /// that still reasons in terms of "whichever unit is current", and widening
  /// the guard's reach by making the map non-nullable would move the check away
  /// from the single place that is meant to own it.
  ///
  /// Keying is what replaces the old "a new unit mid-minute closes the bucket"
  /// rule. It gives the same guarantee — one row never mixes two units'
  /// readings — without the rule's failure mode, which was to close the bucket
  /// on EVERY sample as soon as two units interleaved (see [_MinuteBucket]).
  final Map<String?, _SecondBucket> _buckets = <String?, _SecondBucket>{};

  /// Fold a sample into the current second's bucket.
  ///
  /// Recording is UNCONDITIONAL. An `autoLog` switch used to gate this, which
  /// meant a user could silently turn off the one thing we would later ask them
  /// to export, and nothing told them so. It was not even paying for itself:
  /// one row per minute is roughly 6 MB a year, against the 5 MB cap a single
  /// diagnostic log carries on its own. The setting the user actually needs is
  /// how long to KEEP history, and that is what replaced it.
  void _maybeAutoLog(TelemetrySample s, String? deviceId) {
    // design 0043 §3.1: a history row with no device is not recorded at all.
    // Such rows are unreadable by construction — the History screen aggregates
    // by device, so an unattributed row can only ever be averaged in with units
    // it has nothing to do with, and a 3.7 V power bank folded into a 14 V
    // capacitor's line produces a number matching no physical unit. The guard
    // sits HERE, at the source, and not as a NOT NULL column constraint,
    // because writes go through a background queue: a constraint violation
    // would surface as an exception inside that queue, harder to trace than a
    // dropped sample and able to take unrelated writes down with it.
    //
    // Today the session always has a device by the time telemetry flows
    // (attribution begins at `connecting`, telemetry only at `ready`). This is
    // therefore a guard against the future: once two links can be up at once,
    // one unit disconnecting clears the ambient session while the other keeps
    // streaming, and its samples would land here with no device.
    if (deviceId == null) {
      if (kDebugMode) {
        debugPrint('history: dropped a sample with no device attribution');
      }
      return;
    }
    final t = s.timestamp;
    // 🔑 Truncated to the whole SECOND, and the truncation is what keeps
    // `insertSample`'s merge key correct: two segments of one second flush the
    // identical epoch-ms, so `WHERE timestamp = ?` matches and they combine.
    // Storing each sample's own millisecond instead would make the key a clock
    // reading, and a background backlog decoding two frames in the same
    // millisecond would then be merged as if they were one measurement — data
    // loss whose only trace is the `samples` column (design 0061 §3.12.2).
    final second =
        DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);
    final b = _buckets.putIfAbsent(deviceId, _SecondBucket.new);
    // Only a second rollover closes a bucket now. The unit cannot change under
    // it: it IS the key.
    if (b.second != null && second.isAfter(b.second!)) {
      _flushBucket(deviceId);
    }
    b.second = second;
    b.last = s;
    b.nSamples++;
    if (s.pvlt != null) {
      b.sPvlt += s.pvlt!;
      b.nPvlt++;
    }
    if (s.svlt != null) {
      b.sSvlt += s.svlt!;
      b.nSvlt++;
    }
    if (s.temperatureC != null) {
      b.sTemp += s.temperatureC!;
      b.nTemp++;
    }
    if (s.current != null) {
      b.sCur += s.current!;
      b.nCur++;
    }
  }

  /// Persist the minute currently being accumulated, if any.
  ///
  /// Called when the app may be about to lose control of its own execution —
  /// backgrounded, hidden, or being torn down. A minute
  /// rollover and a disconnect are the *orderly* ways a bucket closes; a
  /// silent suspension is not, and until this existed the partial minute was
  /// simply lost. A 2026-07-28 field capture ended that way: the diagnostic log
  /// held 37 more seconds of packets than the CSV did, with no disconnect event
  /// to explain the gap.
  ///
  /// Flushing resets the bucket, so pausing and resuming inside one minute
  /// sends that minute here in SEVERAL segments. They no longer become several
  /// rows: [HistoryRepo.insertSample] merges a segment into the row already
  /// stored for that (device, minute), weighted by sample count (design 0048).
  ///
  /// This used to read "that is deliberate — each row reports its own `samples`
  /// count, which is more honest than silently merging them". The honesty was
  /// at the wrong layer. `samples` is never rendered on the history screen (it
  /// exists only in the CSV), so what the user actually saw was two rows
  /// stamped with the identical `HH:mm:ss` and no way to tell them apart. How
  /// many segments a minute was cut into is diagnostic, and the diagnostic log
  /// records every trigger — `app paused`, `app hidden`, `link: disconnected` —
  /// so nothing is lost by keeping it there instead.
  ///
  /// The flush TRIGGERS are deliberately unchanged: merging is what makes an
  /// extra flush harmless, so there is no longer any reason to risk dropping a
  /// partial minute by flushing less often.
  ///
  /// Flushes EVERY open bucket: the app is about to lose control of its own
  /// execution, and a unit whose partial minute is left behind because another
  /// unit happened to be current is the loss this exists to prevent.
  void flushPendingHistory() {
    _flushAllBuckets();
    // 🔴 And commit whatever is buffered, or the flush is only half a flush.
    // Since design 0061 T7a a flushed bucket lands in a batch that normally
    // waits ~10 seconds for company — which is exactly the 10 seconds the
    // caller is telling us we may not have. Every caller of this method is
    // saying "we may be about to lose control of our own execution" or "the
    // user is looking at this data RIGHT NOW"; neither can wait for a batch to
    // fill.
    _commitHistoryBuffer(force: true);
  }

  // ---- batched history writes (design 0061 T7) ---------------------------

  /// How long a row may wait in the buffer before it is written regardless.
  ///
  /// 🔑 The batch is "ten SECONDS", not "ten rows", and this is the half that
  /// makes that true. With one unit the two coincide; with a unit that streams
  /// slowly — or that goes quiet without disconnecting — the count alone would
  /// let rows sit in memory indefinitely, and the exposure window is the whole
  /// risk being managed here.
  static const Duration _historyBatchWindow = Duration(seconds: 10);

  /// Rows that trigger an ordinary commit — about ten seconds for one unit.
  ///
  /// Design 0030 T3's figure. It takes the platform round-trips from 60 a
  /// minute (one per second per unit, which is what a per-row write would cost)
  /// to 6 — five more than the one a minute we have today.
  static const int _historyBatchRows = 10;

  /// 🔴 The buffer's hard ceiling, and it is REACHABLE. Ten minutes of one
  /// unit's rows.
  ///
  /// It has to exist because nothing else here provides back-pressure:
  /// [PendingWrites] states plainly that it is "not a queue and not a
  /// scheduler" — it only remembers futures that have ALREADY STARTED, so it
  /// cannot slow anything down. Today that is harmless (one write a minute),
  /// but at 60× the row rate a phone whose storage cannot keep up would pile
  /// writes up without limit and nothing would say so.
  static const int _historyBufferCap = 600;

  /// Rows waiting to be written. Never dropped — see [_commitHistoryBuffer].
  final List<HistoryWrite> _historyBuffer = <HistoryWrite>[];

  /// Whether a batch is in flight. One at a time, deliberately: overlapping
  /// batch writes are how an unbounded pile-up starts.
  bool _historyCommitting = false;

  /// Latched so the overflow is reported once per episode rather than 600
  /// times. Cleared when the buffer drains back below a normal batch.
  bool _historyOverflowLogged = false;

  /// Fires [_historyBatchWindow] after the buffer stopped being empty.
  Timer? _historyBatchTimer;

  /// Rows buffered but not yet committed. For tests and diagnostics.
  int get pendingHistoryRows => _historyBuffer.length;

  void _enqueueHistoryWrite(HistoryWrite w) {
    _historyBuffer.add(w);
    _historyBatchTimer ??= Timer(
        _historyBatchWindow, () => _commitHistoryBuffer(force: true));
    final over = _historyBuffer.length >= _historyBufferCap;
    // 🔴 **The overflow policy: commit early, never drop, always say so.**
    // Which of "commit early / drop the oldest / drop the newest" to pick is a
    // product decision, and this is the one that loses nothing — it just
    // shortens the batch window, degrading towards the behaviour we had before
    // batching existed. What is NOT a choice is doing it silently: the 900×
    // incident's entire legacy is that its only trace was a column nobody
    // reads.
    if (over) _logHistoryBufferOverflow();
    // While a batch is in flight, ordinary fullness waits for it — that is the
    // back-pressure. Overflow does not wait.
    if (_historyCommitting && !over) return;
    if (over || _historyBuffer.length >= _historyBatchRows) {
      _commitHistoryBuffer();
    }
  }

  /// Hand the buffered rows to one batched transaction.
  ///
  /// [force] commits a partial batch — used by [flushPendingHistory], i.e. by
  /// every path that has a reason not to wait.
  void _commitHistoryBuffer({bool force = false}) {
    if (_historyBuffer.isEmpty) return;
    if (_historyCommitting && !force && _historyBuffer.length < _historyBufferCap) {
      return;
    }
    final batch = List<HistoryWrite>.of(_historyBuffer);
    _historyBuffer.clear();
    _historyBatchTimer?.cancel();
    _historyBatchTimer = null;
    _historyCommitting = true;
    _pending.add(_lastHistoryWrite = _history.insertSamples(batch).whenComplete(() {
      _historyCommitting = false;
      if (_historyBuffer.length < _historyBatchRows) {
        _historyOverflowLogged = false;
      }
      // Anything that accumulated while that write was running goes now —
      // without this the buffer would sit full until the next sample arrived.
      if (_historyBuffer.length >= _historyBatchRows) _commitHistoryBuffer();
    }));
  }

  void _logHistoryBufferOverflow() {
    if (_historyOverflowLogged) return;
    _historyOverflowLogged = true;
    _pending.add(_logs.insertLog(
      LogEntry.event(
        'history: write buffer reached ${_historyBuffer.length} rows '
        '(cap $_historyBufferCap) - committing early; storage is not keeping up',
        appBuild: _appBuild,
      ),
      maxBytes: _settings.logTrimBudget,
    ));
  }

  void _flushAllBuckets() {
    for (final deviceId in _buckets.keys.toList()) {
      _flushBucket(deviceId);
    }
  }

  /// Write one unit's current minute to history, then reset that bucket.
  ///
  /// The bucket object is reset in place rather than dropped, so a caller
  /// holding a reference to it (see [_maybeAutoLog]) keeps writing into the
  /// same one instead of silently filling a bucket nobody will flush.
  void _flushBucket(String? deviceId) {
    final b = _buckets[deviceId];
    if (b == null) return;
    if (b.isOpen) {
      final avg = b.last!.copyWith(
        // 🔑 The BUCKET's start, not the last sample's own instant — see
        // [_maybeAutoLog] for why the truncation is what keeps segments of one
        // second mergeable.
        timestamp: b.second,
        pvlt: b.nPvlt > 0 ? b.sPvlt / b.nPvlt : null,
        svlt: b.nSvlt > 0 ? b.sSvlt / b.nSvlt : null,
        temperatureC: b.nTemp > 0 ? (b.sTemp / b.nTemp).round() : null,
        current: b.nCur > 0 ? b.sCur / b.nCur : null,
      );
      // Buffered, not written: at one row per second per unit a transaction
      // each would be sixty a minute. See [_enqueueHistoryWrite].
      _enqueueHistoryWrite(HistoryWrite(
        sample: avg,
        deviceId: deviceId,
        samples: b.nSamples,
        appBuild: _appBuild,
        // Null, not 0.0, when the window folded no live GPS sample: the phone
        // was not measured standing still, it was not measured at all.
        speedMps: b.nSpeed > 0 ? b.sSpeed / b.nSpeed : null,
        accelMps2: b.nAccel > 0 ? b.sAccel / b.nAccel : null,
        gLongMs2: b.nGLong > 0 ? b.sGLong / b.nGLong : null,
        gLatMs2: b.nGLat > 0 ? b.sGLat / b.nGLat : null,
        bucketS: 1,
      ));
    }
    b.second = null;
    b.last = null;
    b.sPvlt = b.sSvlt = b.sTemp = b.sCur = 0;
    b.nPvlt = b.nSvlt = b.nTemp = b.nCur = 0;
    b.sSpeed = b.sAccel = 0;
    b.nSpeed = b.nAccel = 0;
    b.sGLong = b.sGLat = 0;
    b.nGLong = b.nGLat = 0;
    b.nSamples = 0;
  }

  // ---- the phone's own speed (design 0042 §3.9) --------------------------

  /// Fold one live GPS sample into every OPEN bucket.
  ///
  /// Ruling (b)+(d) of 2026-08-07, and both halves matter:
  ///
  ///  * **(d) all open buckets, not one.** `_buckets` is keyed by device and
  ///    each one is opened by that unit's own telemetry, so there is no such
  ///    thing as "the current bucket" — there are zero to N. Speed is a
  ///    property of the phone, so with two units connected there is no
  ///    principled way to pick one, and both get it.
  ///  * **(b) zero connections ⇒ nothing lands.** No unit connected means no
  ///    open bucket, and this method then does nothing. It deliberately does
  ///    NOT open one: a bucket keyed `null` is precisely the device-less
  ///    history row design 0043 §3.1 refuses to write, and a minute of speed
  ///    attributed to no unit is unreadable by the History screen, which
  ///    aggregates by device.
  ///
  /// 🔴 The controller upstream KEEPS RUNNING while nothing is connected and
  /// the card keeps showing live speed — only the recording stops. Written down
  /// because the shape of it invites a later reader to "fix" the missing rows,
  /// which would recreate the pressure for a null bucket.
  ///
  /// Only LIVE samples are folded ([_onSpeedEstimate] filters): a held or lost
  /// reading is the speed from before the tunnel, and averaging it into the
  /// minute would record a measurement nobody took.
  void foldSpeedSample({
    double? speedMps,
    double? accelMps2,
    double? gLongMs2,
    double? gLatMs2,
  }) {
    if (_buckets.isEmpty) return;
    for (final b in _buckets.values) {
      if (!b.isOpen) continue;
      if (speedMps != null) {
        b.sSpeed += speedMps;
        b.nSpeed++;
      }
      if (accelMps2 != null) {
        b.sAccel += accelMps2;
        b.nAccel++;
      }
      if (gLongMs2 != null) {
        b.sGLong += gLongMs2;
        b.nGLong++;
      }
      if (gLatMs2 != null) {
        b.sGLat += gLatMs2;
        b.nGLat++;
      }
    }
  }

  /// Subscribe to the GPS estimate stream, so recorded minutes carry the
  /// phone's speed.
  ///
  /// Wired from the composition root rather than constructed here, for the same
  /// reason as [bindTelemetryHealth]: this controller must not know how to
  /// obtain a location, only what to do with one that arrives. The stream is
  /// silent whenever the GNSS gate is shut — and the gate is shut whenever the
  /// master switch is off, since with it off no face lays out the speed card —
  /// so "detection off ⇒ nothing recorded" needs no check of its own here.
  void bindSpeedEstimates(Stream<SpeedEstimate> estimates) {
    unawaited(_speedSub?.cancel());
    // A rebind is a new stream and therefore a new series: intervals measured
    // across the seam would span whatever gap the rebind covered.
    _resetSpeedTiming();
    _speedSub = estimates.listen(_onSpeedEstimate,
        onDone: _resetSpeedTiming, onError: (_) => _resetSpeedTiming());
  }

  StreamSubscription<SpeedEstimate>? _speedSub;

  void _onSpeedEstimate(SpeedEstimate e) {
    _foldSpeedTiming(e);
    // Held and lost readings are the value from BEFORE the signal went, marked
    // as such on screen. Averaging one into a recorded minute would strip the
    // mark and leave a number claiming to be a measurement.
    if (e.state != SpeedState.live) return;
    foldSpeedSample(speedMps: e.vSmoothMps);
  }

  // ---- GNSS delivery timing (design 0071 follow-up, FB-89) ----------------
  //
  // 🔑 **What this measures and why it is worth a log line.** `SpeedEstimator`'s
  // M2 note records a delivery latency of **2.1 s** between the GNSS chipset and
  // this isolate — observed ONCE, while chasing a different bug, and never
  // characterised since. Every lag figure design 0071 argues about (§3.3's
  // 1.50 s, the 1.03 s α = 0.85 now buys) is measured from the moment the
  // sample reaches US. If the delivery in front of that is routinely a second
  // or more, then α is being tuned against the small half of the problem and
  // the ceiling is somewhere else entirely — and nobody can tell which without
  // a number. So: measure first, tune second.
  //
  // It also settles a second open question for free. 0071 §2.2 asserts iOS
  // delivers ~1 Hz, sourced to a code comment and explicitly marked 未實測 —
  // `dt_med` is that measurement.
  //
  // 🔴 **Why here and not in the estimator or the controller that owns the
  // plugin.** `speed_estimator.dart` imports `dart:async` and `dart:math` and
  // nothing else, on purpose; `GpsSpeedController` has no log repo. This
  // controller already receives every [SpeedEstimate] and already holds a
  // [LogRepo], so the whole feature is arithmetic over data that was already
  // arriving here — zero new dependencies, zero new subscriptions.
  //
  // 🔴 **G5 (design 0042's privacy red line) is why this reads exactly two
  // fields.** [SpeedEstimate] cannot carry a coordinate, but it does carry a
  // speed, and a log of speeds against timestamps IS a journey. Nothing below
  // touches [SpeedEstimate.vSmoothMps]; the line that gets written contains
  // durations and counts and nothing else. Rechecked deliberately: the emitted
  // string has no speed, no accuracy, no state, no device id.

  /// One line per full window; a window closes at whichever comes first.
  static const int _speedTimingMaxSamples = 60;
  static const Duration _speedTimingMaxSpan = Duration(seconds: 60);

  /// Below this a window is dropped without a line. A median over three points
  /// is not a measurement of anything, and a stream that only ever delivers
  /// three samples before stopping would otherwise fill the log with them.
  static const int _speedTimingMinSamples = 5;

  final List<int> _speedLagUs = <int>[];
  final List<int> _speedDtUs = <int>[];

  /// `lastLiveAt` of the previous estimate — the discriminator for "is this a
  /// new sample". See [_foldSpeedTiming].
  DateTime? _speedTimingLastLiveAt;

  /// `t` of the previous NEW sample, for the interval. Null also means "the
  /// chain is broken, do not measure across this gap".
  DateTime? _speedTimingPrevT;

  /// `t` of the first sample in the open window.
  DateTime? _speedTimingWindowStart;

  /// Accumulate one estimate's timing, and close the window when it is full.
  ///
  /// 🔴 **Only estimates carrying a NEW fix count.** The stream also fires on
  /// [SpeedEstimator.tick] whenever the state or the quality changes, and those
  /// carry the previous sample's [SpeedEstimate.lastLiveAt] with a fresh
  /// [SpeedEstimate.t]. Counting one as a sample would report an interval of
  /// however long the tick happened to land after the fix — pulling `dt_med`
  /// below the true sampling period and inventing a receiver faster than the
  /// one in the phone. `lastLiveAt` changing is what makes it a new sample;
  /// `t` changing is not, and `state == live` is not either.
  ///
  /// 📌 The FB-56 sustain branch (a fix with no Doppler speed, keeping a parked
  /// scooter's zero alive) DOES move `lastLiveAt` and therefore does count. That
  /// is correct: a sample arrived from the receiver, which is the event being
  /// timed. This measures DELIVERY, not how many of the deliveries carried a
  /// speed.
  void _foldSpeedTiming(SpeedEstimate e) {
    // A gap ends the interval chain. `dt` answers "how often does the platform
    // deliver", and a value spanning a tunnel answers "how long was the
    // tunnel" — one outlier of 30 s would drag p90 on its own. The window's
    // accumulated samples are kept: what broke is the link between the sample
    // before the gap and the one after it, not the ones already measured.
    if (e.state != SpeedState.live) {
      _speedTimingPrevT = null;
      return;
    }
    final liveAt = e.lastLiveAt;
    if (liveAt == null) return;
    if (_speedTimingLastLiveAt != null &&
        liveAt.isAtSameMomentAs(_speedTimingLastLiveAt!)) {
      return; // a tick: same measurement, later `t`
    }
    // ⚠️ CHANGED, not merely UNCHANGED-OR-EARLIER. An out-of-order delivery
    // (the platform handing us a fix stamped before one we already have) is a
    // new sample and one of the more interesting things this line could
    // discover, so it is counted rather than dropped as a duplicate. It cannot
    // corrupt `dt` either, because intervals are measured on `t` — our own
    // clock — and only `lag` reads the platform's stamp at all.
    _speedTimingLastLiveAt = liveAt;

    // Delivery lag: our clock at the moment we learned it, minus the platform's
    // stamp for when it was taken. ⚠️ Recorded SIGNED. Clamping a negative to
    // zero the way `_ageAt` does would be wrong here: `_ageAt` protects a state
    // machine from clock skew, whereas skew is one of the things this line
    // exists to expose. A median that comes out negative means the two clocks
    // disagree, which is a far more useful thing to read than a floor of 0.00.
    _speedLagUs.add(e.t.difference(liveAt).inMicroseconds);
    final prev = _speedTimingPrevT;
    if (prev != null) _speedDtUs.add(e.t.difference(prev).inMicroseconds);
    _speedTimingPrevT = e.t;
    _speedTimingWindowStart ??= e.t;

    if (_speedLagUs.length >= _speedTimingMaxSamples ||
        e.t.difference(_speedTimingWindowStart!) >= _speedTimingMaxSpan) {
      _flushSpeedTiming();
    }
  }

  /// Write the window's summary, then start a new one.
  ///
  /// ⛔ One line per window, never one per sample: at 1 Hz a line per sample is
  /// 3,600 rows an hour of a log the user is expected to send us, and it would
  /// push the evidence out of the byte budget (`logTrimBudget`) that the rest
  /// of `feedback_log` depends on.
  void _flushSpeedTiming() {
    final n = _speedLagUs.length;
    if (n >= _speedTimingMinSamples) {
      final lags = List<int>.of(_speedLagUs)..sort();
      final dts = List<int>.of(_speedDtUs)..sort();
      // `dt` has one fewer sample than `lag` in an unbroken window, and fewer
      // still when a gap broke the chain — so it is reported with its own
      // count rather than left for the reader to assume n−1.
      final dtn = dts.length;
      _pending.add(_logs.insertLog(
        LogEntry.event(
          'speed-timing: n=$n dt_n=$dtn '
          'dt_med=${_speedTimingSecs(dts, 50)} '
          'dt_p90=${_speedTimingSecs(dts, 90)} '
          'lag_med=${_speedTimingSecs(lags, 50)} '
          'lag_p90=${_speedTimingSecs(lags, 90)}',
          appBuild: _appBuild,
        ),
        maxBytes: _settings.logTrimBudget,
      ));
    }
    _speedLagUs.clear();
    _speedDtUs.clear();
    _speedTimingWindowStart = null;
  }

  /// Nearest-rank percentile of [sorted] (microseconds), as `1.05s`.
  ///
  /// Nearest-rank rather than an interpolating definition because every value
  /// it can print is a value that was actually measured — a median of `1.02s`
  /// on a stream that only ever delivered 1.00 s and 1.05 s would be an
  /// artefact of the statistic, and this line exists to be believed literally.
  static String _speedTimingSecs(List<int> sorted, int p) {
    if (sorted.isEmpty) return '-';
    var i = ((p / 100) * sorted.length).ceil() - 1;
    if (i < 0) i = 0;
    if (i >= sorted.length) i = sorted.length - 1;
    return '${(sorted[i] / 1000000).toStringAsFixed(2)}s';
  }

  /// Drop the window without writing it.
  ///
  /// The stream ending is not the end of a measurement, it is the loss of one:
  /// the samples in hand belong to a session that stopped for reasons
  /// (lifecycle gate, master switch, a rebind) that have nothing to do with GNSS
  /// timing, and a short window flushed here would report the phone's sampling
  /// rate over whatever fraction of a minute the app happened to be in the
  /// foreground.
  void _resetSpeedTiming() {
    _speedLagUs.clear();
    _speedDtUs.clear();
    _speedTimingLastLiveAt = null;
    _speedTimingPrevT = null;
    _speedTimingWindowStart = null;
  }

  /// Subscribe to the acceleration stream (design 0044 §3.5 / Phase 2).
  ///
  /// A second subscription rather than a field on the speed estimate, because
  /// the two series do not have the same length: acceleration needs a full
  /// window before it exists, so the first couple of seconds of every ride have
  /// a speed and no slope. Folding them separately is what lets that minute
  /// record the speed it did measure and leave `accel` null.
  ///
  /// 🔑 This stream carries the RAW slope. The deadband and quantisation that
  /// keep the card readable are applied on the way to the screen and nowhere
  /// else — a recorded 0.0 must mean "measured zero", never "rounded to zero".
  ///
  /// Nothing arrives while the acceleration estimator is warming or suppressed,
  /// so "a frozen speed must not record an acceleration" needs no check here
  /// either (0044 G2 is enforced at the source).
  void bindAccelEstimates(Stream<AccelEstimate> estimates) {
    unawaited(_accelSub?.cancel());
    _accelSub = estimates.listen(_onAccelEstimate);
  }

  StreamSubscription<AccelEstimate>? _accelSub;

  void _onAccelEstimate(AccelEstimate e) =>
      foldSpeedSample(accelMps2: e.aMps2);

  /// Subscribe to the G meter's sample stream (design 0045 §3.7 / Q4).
  ///
  /// A third subscription, for the same reason there is a second: the three
  /// series have different lifetimes. The G meter can be on while the GPS is
  /// off and the other way round, so a minute may carry any combination of the
  /// four columns and the ones it did not measure must stay NULL.
  ///
  /// 🔑 The stream carries the ESTIMATOR's metres per second squared — before
  /// the deadband and the 0.01 g quantiser. A recorded 0.0 therefore means
  /// "measured zero", never "rounded to zero"; and the column's unit matches
  /// `accel` next to it, so the two can be read together without a conversion.
  ///
  /// Nothing arrives unless the ride streams are open, and those are open only
  /// when the card is on screen — which needs the switch AND a valid
  /// calibration. "Off or uncalibrated ⇒ nothing recorded" therefore needs no
  /// check here, exactly as it needs none for speed.
  void bindGForceEstimates(Stream<GForceEstimate> samples) {
    unawaited(_gForceSub?.cancel());
    _gForceSub = samples.listen(_onGForceEstimate);
  }

  StreamSubscription<GForceEstimate>? _gForceSub;

  void _onGForceEstimate(GForceEstimate s) =>
      foldSpeedSample(gLongMs2: s.longMs2, gLatMs2: s.latMs2);

  // ---- design 0103: rows from the multi-link experiment's secondary links --
  //
  // A secondary link is its own BleService, so none of its frames reach the
  // subscriptions above. These three entry points are how its rows get
  // recorded, and every one of them is keyed by the id the LINK names — never
  // by [_session], which belongs to the primary link. That is the FB-41 rule
  // ("a row is attributed to the unit that sent it") applied to the case it was
  // written for. Nothing calls them in a normal build.

  /// One decoded frame from a secondary link: history row + alert evaluation,
  /// both under [deviceId].
  void recordExtraSample(String deviceId, TelemetrySample s) {
    _maybeAutoLog(s, deviceId);
    _alerts?.onSample(deviceId, s);
  }

  /// A packet/event crossing a secondary link. [BlePacketEvent.deviceId] is
  /// always set by the transport for link traffic; [fallbackDeviceId] covers
  /// service-level lines that name no link.
  void logExtraPacket(BlePacketEvent e, {String? fallbackDeviceId}) {
    if (e.direction != LogDirection.event && !_settings.rawPacketLog) return;
    final deviceId = e.deviceId ?? fallbackDeviceId;
    _pending.add(_logs.insertLog(
      LogEntry.fromBytes(
        e.direction,
        e.bytes,
        at: e.at,
        note: e.note,
        deviceId: deviceId,
        // Secondary links open no session in [SessionContext] (that object
        // tracks the primary's "current" unit), so their rows carry none
        // rather than borrow the primary's number.
        sessionId: null,
        appBuild: _appBuild,
      ),
      maxBytes: _settings.logTrimBudget,
    ));
  }

  /// Close [deviceId]'s open history second — its secondary link dropped.
  void flushHistoryFor(String deviceId) => _flushBucket(deviceId);

  /// [deviceId]'s secondary link dropped or was released: its alert episode
  /// ends with it (design 0080 §3.3.2), exactly as a primary's does in
  /// [_onLinkState], and nobody else's does.
  ///
  /// Separate from [flushHistoryFor] because that one is only called for a
  /// link that was online, and a reset has no such precondition: clearing a
  /// unit with nothing raised is a no-op, while skipping one that has
  /// something raised is the 2026-12-24 review's bug.
  void secondaryLinkLost(String deviceId) => _alerts?.onLinkLost(deviceId);

  void _onPacket(BlePacketEvent e) {
    if (!_settings.rawPacketLog) return;
    // The event names the link it crossed. Prefer that over "whichever unit is
    // current", which is what stamped one unit's frames with another's identity
    // whenever a superseded setup was still emitting (FB-41/FB-42), and which
    // would stop being a race and start being the norm with two links. The
    // session number then comes from THAT unit's session, never from the
    // ambient one — a session id may only travel with a row that belongs to it.
    final deviceId = e.deviceId ?? _session.deviceId;
    final entry = LogEntry.fromBytes(
      e.direction,
      e.bytes,
      at: e.at,
      note: e.note,
      deviceId: deviceId,
      sessionId: _session.sessionIdFor(deviceId),
      appBuild: _appBuild,
    );
    _pending.add(_logs.insertLog(entry, maxBytes: _settings.logTrimBudget));
  }

  /// The most recent history write, so the demo purge can run after it.
  Future<void>? _lastHistoryWrite;

  /// The demo unit whose link is up, from its `ready` until its rows are
  /// purged (design 0097); null otherwise. Also what stops a second `ready`
  /// on the same link from seeding the 24 h twice.
  String? _demoSession;

  /// design 0097 §2.3: seed a demo link's past on `ready`; delete every demo
  /// row once it is gone. The purge is chained after the last write — the
  /// disconnect flush in [_onLinkState] commits the demo's final seconds, and
  /// deleting before they land would leave them behind.
  void _onDemoLinkState(BleLinkState s) {
    if (s == BleLinkState.ready) {
      final kind = DemoKind.fromId(_ble.connectedDeviceId);
      if (kind == null || _demoSession == kind.id) return;
      _demoSession = kind.id;
      _pending.add(_lastHistoryWrite = _history.insertSamples(
          demoHistorySeed(kind, DateTime.now(), appBuild: _appBuild)));
    }
    final ended = _demoSession;
    if (s == BleLinkState.disconnected && ended != null) {
      _demoSession = null;
      // After the last write whether or not it SUCCEEDED: a failed write must
      // not leave demo rows behind until the next launch.
      final after = (_lastHistoryWrite ?? Future<void>.value())
          .then<void>((_) {}, onError: (Object _) {});
      _pending.add(after.then((_) => _history.purgeDemoRows(deviceId: ended)));
    }
  }

  void _onLinkState(BleLinkState s) {
    // The three states `ConnectionController` opens the session on, so the
    // session already names the unit by the time this listener runs (it
    // subscribed first). Captured on every one of them, not only on `ready`,
    // because frames flow from `connecting` on and can raise an alert before
    // `ready` arrives.
    if (s == BleLinkState.connecting ||
        s == BleLinkState.connected ||
        s == BleLinkState.ready) {
      _notePrimaryLinkDevice(_session.deviceId);
    }
    if (s == BleLinkState.ready) {
      // Grace period before the first frame, for the unit that just came up.
      // The frame count restarts with it: "has this CONNECTION heard anything"
      // is the question, and a previous connection's frames do not answer it.
      _watchFor(_session.deviceId)
        ..lastSampleAt = DateTime.now()
        ..samples = 0;
      _stallTimer?.cancel();
      _stallTimer = Timer.periodic(_stallCheckInterval, (_) => _evaluateStall());
    }
    if (s == BleLinkState.disconnected) {
      _stallTimer?.cancel();
      _stallTimer = null;
      // A disconnect has its own empty state; it is not a stall. Nothing is
      // being watched once the last link is gone, so drop the watches rather
      // than leaving them to report an age no link is producing.
      _stalls.clear();
      // Persist every open partial window before clearing live state — and
      // COMMIT it (design 0061 T7a). Buffering it would leave the last seconds
      // of a session waiting for a tenth row that, the link being gone, is
      // never going to arrive.
      flushPendingHistory();
      // Same reason as the readouts below, but it has to be unconditional: a
      // trace kept across a disconnect would be redrawn against the NEXT unit's
      // axis, joining two units with a line neither of them produced.
      _trend.clear();
      // Clear the live readouts so the dashboard doesn't show stale values.
      if (hasData) {
        _sample = TelemetrySample.empty();
        notifyListeners();
      }
      // design 0080 §3.3.2 — this unit's alert machines reset and its
      // per-event counters go to zero. 🔴 Nothing is EMITTED by this: there is
      // no "alert cleared" message, because we did not observe it clear, we
      // stopped observing. Same honesty rule as design 0038, and the same
      // reason the trend buffer above is cleared rather than left to be
      // redrawn against the next unit's axis.
      //
      // 🔑 THIS link's unit only, captured while it was up — a secondary that
      // is still connected keeps its episode (2026-12-24 review); see
      // [_primaryLinkDeviceId] for why the session cannot be asked here.
      final lost = _primaryLinkDeviceId;
      _primaryLinkDeviceId = null;
      if (lost != null) _alerts?.onLinkLost(lost);
    }
    // After the flush above, so the purge it schedules follows the last write.
    _onDemoLinkState(s);
  }

  @override
  void dispose() {
    // Buffered rows go NOW rather than with the timer that is about to be
    // cancelled — see [flushPendingHistory]. `AppServices.dispose` also calls
    // it before draining, but a controller disposed on its own (tests, and any
    // future partial teardown) must not silently drop what it was holding.
    flushPendingHistory();
    _historyBatchTimer?.cancel();
    _historyBatchTimer = null;
    _stallTimer?.cancel();
    unawaited(_speedSub?.cancel());
    // Cancelling does not fire `onDone`, so the partial window is dropped here
    // explicitly — see [_resetSpeedTiming] for why it is dropped and not
    // flushed.
    _resetSpeedTiming();
    unawaited(_accelSub?.cancel());
    unawaited(_gForceSub?.cancel());
    unawaited(_telemetrySub?.cancel());
    unawaited(_packetSub?.cancel());
    unawaited(_linkSub?.cancel());
    _trend.dispose();
    super.dispose();
  }
}
