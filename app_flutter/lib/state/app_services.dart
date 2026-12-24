/// OpenSmartBatt — composition root for the state layer.
///
/// Opens the app database, constructs the repositories + the BLE service, and
/// wires the four [ChangeNotifier] controllers. Created once at startup (see
/// `bootstrap.dart`) and provided to the widget tree via `MultiProvider`.
///
/// Owns the lifecycle of everything IO-bound: call [dispose] on app teardown to
/// release the controllers' stream subscriptions, the BLE link and the DB.
library;

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import '../ble/ble.dart';
import '../config/app_config.dart';
import '../config/multi_link_config.dart';
import '../data/data.dart';
import '../platform/platform.dart';
import '../protocol/protocol.dart';
import '../ui/util/alert_thresholds_lookup.dart';
import 'alert_controller.dart';
import 'build_info.dart';
import 'connection_controller.dart';
import 'device_controller.dart';
import 'device_facts_controller.dart';
import 'g_force_controller.dart';
import 'gps_speed_controller.dart';
import 'multi_link_controller.dart';
import 'session_context.dart';
import 'settings_controller.dart';
import 'telemetry_controller.dart';
import 'vehicle_controller.dart';

/// Holds the long-lived services + controllers for the app.
class AppServices {
  AppServices._({
    required this.appDb,
    required this.ble,
    required this.historyRepo,
    required this.deviceRepo,
    required this.deviceFactsRepo,
    required this.settingsRepo,
    required this.logRepo,
    required this.autoConnectArmRepo,
    required this.restoredArm,
    required this.selfCheckRepo,
    required this.settings,
    required this.devices,
    required this.facts,
    required this.connection,
    required this.telemetry,
    required this.speed,
    required this.gforce,
    required this.alerts,
    required this.multiLink,
    required this.vehicleRepo,
    required this.vehicles,
    required this.pending,
    required this.appBuild,
    required this.platform,
  });

  final AppDatabase appDb;
  final BleService ble;

  final HistoryRepo historyRepo;
  final DeviceRepo deviceRepo;
  final DeviceFactsRepo deviceFactsRepo;
  final SettingsRepo settingsRepo;
  final LogRepo logRepo;

  /// design 0060 (FB-67): the armed iOS autoConnect hand-off, persisted so it
  /// outlives a process iOS reclaims.
  final AutoConnectArmRepo autoConnectArmRepo;

  /// What the PREVIOUS run was waiting for when it stopped existing, or null.
  ///
  /// Read once here — before any controller can write to the table — and kept
  /// so `bootstrap()` can put it in the `cold-start:` line (design 0060 §3.5).
  /// [connection] has already been handed the same value and owns the actual
  /// reconciliation; this field is the instrument's copy, not a second
  /// authority.
  final AutoConnectArm? restoredArm;

  /// review Q2 (schema v34): the last capacitor self-check outcome this phone
  /// saw, per unit. [connection] reads and writes it; exposed for tests.
  final SelfCheckRepo selfCheckRepo;

  final SettingsController settings;
  final DeviceController devices;

  /// What each unit said about ITSELF, cached whether or not it was ever named
  /// (design 0057). 🔴 Serves the read-back of past records only — see
  /// [DeviceFacts] for the boundary, and note that [connection] holds this to
  /// WRITE and never to route.
  final DeviceFactsController facts;
  final ConnectionController connection;
  final TelemetryController telemetry;

  /// GPS speed (design 0042). Constructed unconditionally but INERT until all
  /// three of its lifecycle gates are opened, so a build where nobody ever
  /// selects the `riding` watchface never touches the location plugin.
  final GpsSpeedController speed;

  /// The G meter (design 0045). Constructed unconditionally and, like [speed],
  /// INERT until its gate opens — a build where nobody turns the switch on and
  /// calibrates never touches the accelerometer.
  final GForceController gforce;

  /// design 0080 P3 — the warning state machine and the notifications it
  /// produces. Constructed unconditionally and, like the two above, INERT until
  /// its gate opens: ruling Q4 ships `alerts_enabled` OFF, and
  /// [LocalAlertNotifier] does not touch the notification plugin until
  /// something asks it to post or to request a permission.
  final AlertController alerts;

  /// design 0103's experiment, or null — null unless the build was made with
  /// `--dart-define=OSB_MULTILINK=true` (or a test asked for one).
  final MultiLinkController? multiLink;

  /// design 0106 Phase 2 — the vehicles. Constructed unconditionally and, like
  /// the gated controllers above, INERT until a car exists: an install that
  /// never creates one has three empty tables and the pre-0106 home page.
  final VehicleRepo vehicleRepo;
  final VehicleController vehicles;

  /// Fire-and-forget database writes still in flight. Drained by [dispose]
  /// before the database closes; see [PendingWrites].
  final PendingWrites pending;

  /// This build (`version+buildNumber`) and OS description, resolved ONCE at
  /// startup. Stamped on every recorded row and reused by the export preamble,
  /// so no export path waits on a plugin channel — and, more importantly, so
  /// the build named in a file's header and the build stamped on its rows can
  /// never disagree about the same run. Falls back to [kUnknownEnv] where the
  /// channel is unavailable; a missing version must never fail an export.
  final String appBuild;
  final String platform;

  /// Open the DB and assemble the full graph.
  ///
  /// - [dbPath]/[dbFactory]: injection points for tests (sqflite_common_ffi).
  /// - [ble]: inject a fake/stub [BleService] in tests; defaults to the real one.
  /// - [parser]: device-metadata parser forwarded to
  ///   the default [BleService]. The open build passes [NoopMetadataParser];
  ///   a closed composition root injects its own. Ignored when [ble] is provided.
  /// - [profiles]: the protocols the default [BleService] may speak (design
  ///   0099). Null = RCE only, which is what the open build passes. A closed
  ///   composition root may add its own. Ignored when [ble] is provided.
  /// - [monitor]: inject a fake background-monitor handle in tests; defaults to
  ///   the platform's implementation (Android foreground service, else no-op).
  /// - [alertNotifier]: inject a fake local-notification handle in tests;
  ///   defaults to the platform's ([NoopAlertNotifier] off Android/iOS).
  /// - [config]: this edition's branding (design 0092). Only two controllers
  ///   need it, and only for the PRE-l10n seeds they hold — the notification
  ///   titles and the Android alert channel's name. Everything else reads it
  ///   from [AppConfigScope], which does not exist yet at this point.
  static Future<AppServices> create({
    String? dbPath,
    AppDatabase? appDatabase,
    BleService? ble,
    MonitorService? monitor,
    AlertNotifier? alertNotifier,
    MetadataParser parser = const NoopMetadataParser(),
    List<DeviceProfile>? profiles,
    AppConfig config = AppConfig.open,
    bool multiLinkBuild = kMultiLinkBuild,
    BleService Function()? multiLinkBleFactory,
    // Tests only: the presence window (2026.11.12/004) is measured on this.
    DateTime Function()? multiLinkClock,
  }) async {
    final db = appDatabase ?? await AppDatabase.open(path: dbPath);
    final bleService = ble ?? BleService(parser: parser, profiles: profiles);
    // Resolved before any controller exists, so the very first recorded row
    // already carries it.
    final env = await resolveBuildInfo();
    final monitorService = monitor ?? MonitorService.forPlatform();

    final historyRepo = HistoryRepo(db.db);
    final deviceRepo = DeviceRepo(db.db);
    final deviceFactsRepo = DeviceFactsRepo(db.db);
    final settingsRepo = SettingsRepo(db.db);
    final logRepo = LogRepo(db.db);
    final autoConnectArmRepo = AutoConnectArmRepo(db.db);
    final vehicleRepo = VehicleRepo(db.db);
    // design 0097 §2.3 ②: whatever a demo left behind — a process killed
    // mid-demo never reaches the purge on disconnect — goes before anything
    // can read or export it.
    await historyRepo.purgeDemoRows();
    // design 0060 §3.3: read BEFORE the controller exists, so the value handed
    // to it cannot have been written by it. Same shape as `lastSessionId()`
    // below — a single read the composition root already does at this point.
    final restoredArm = await autoConnectArmRepo.read();
    // review Q2: read before the controller exists, like the arm above, so the
    // repeat-check guard is never consulted against an unloaded table. A
    // failed read is handed on as null and the guard turns conservative (see
    // `ConnectionController.selfCheckFailedBefore`) rather than off — and
    // rather than failing the whole startup over one safety prompt.
    final selfCheckRepo = SelfCheckRepo(db.db);
    List<SelfCheckRecord>? restoredSelfChecks;
    try {
      restoredSelfChecks = await selfCheckRepo.readAll();
    } catch (_) {
      restoredSelfChecks = null;
    }

    // ONE tracker shared by everything that writes without awaiting, so
    // [dispose] can drain the lot before closing the database.
    final pending = PendingWrites();
    final settings = SettingsController(settingsRepo,
        history: historyRepo, pending: pending);
    // `settings:` so a rebind's home-tile move reaches the settings
    // controller's copy too (2026-12-24 review; see [DeviceController.rebind]).
    final devices = DeviceController(deviceRepo, settings: settings);
    // design 0077 path A (FB-93) — the composition root is the only place that
    // holds both halves: the repos know how to filter by `device_id`, the
    // controller knows which ids one record has worn. Wiring them here keeps
    // `HistoryRepo`/`LogRepo` free of any notion of a saved device (see
    // `device_id_aliases.dart` for why that separation is worth a typedef).
    //
    // ⚠️ Reads `devices.deviceFor` — in-memory, already loaded — so the
    // resolver stays synchronous as `_scope` requires. Before the first
    // `load()` it answers "no aliases", which narrows a query to the current
    // id: the same answer as an un-rebound unit, and the honest one, since at
    // that point the app genuinely does not know of any former id.
    List<String> aliasesOf(String id) => devices.deviceFor(id)?.formerIds ?? const <String>[];
    historyRepo.idAliases = aliasesOf;
    logRepo.idAliases = aliasesOf;
    final facts = DeviceFactsController(deviceFactsRepo);
    // ONE session context shared by both controllers, so the log events and the
    // packet/history rows are attributed to the same unit — attribution has to
    // come from a single place or the two writers will disagree. Seed
    // the counter from storage to keep session ids monotonic across restarts.
    final session = SessionContext()..seed(await logRepo.lastSessionId());
    final vehicles =
        VehicleController(vehicleRepo, devices: devices, pending: pending);
    final connection = ConnectionController(
      bleService,
      settings: settings,
      devices: devices,
      facts: facts,
      logs: logRepo,
      session: session,
      appBuild: env.build,
      monitor: monitorService,
      pending: pending,
      autoConnectArm: autoConnectArmRepo,
      selfChecks: selfCheckRepo,
      config: config,
    );
    connection.restoreSelfChecks(restoredSelfChecks);
    final telemetry = TelemetryController(
      bleService,
      settings: settings,
      history: historyRepo,
      logs: logRepo,
      session: session,
      appBuild: env.build,
      pending: pending,
    );
    // design 0103: the multi-link experiment exists only in a build that asked
    // for it. Each secondary link gets a BleService of its own, built exactly
    // like the primary's.
    final MultiLinkController? multiLink = multiLinkBuild
        ? MultiLinkController(
            connection: connection,
            devices: devices,
            telemetry: telemetry,
            settings: settings,
            bleFactory: multiLinkBleFactory ??
                () => BleService(parser: parser, profiles: profiles),
            clock: multiLinkClock,
            vehicles: vehicles,
            primaryBle: bleService,
          )
        : null;
    // design 0080 P3. Thresholds arrive as a CLOSURE rather than as a set of
    // controller references, so `resolveThresholds()` keeps being the app's one
    // threshold source (§3.8) while `lib/state` keeps its back turned on
    // `lib/ui`, where the four inputs are already gathered.
    //
    // 🔑 The three ids inside it are not interchangeable. The unit being judged
    // is the one the SESSION is recording, which is also what `liveDeviceId`
    // has to be — passing `connection.connectedDeviceId` instead would name the
    // DESIRED unit while a connect is still in flight and hand this frame the
    // previous unit's limits (design 0079 §0.3, and the reason
    // `watchAlertThresholds` documents the same pairing).
    final alerts = AlertController(
      devices: devices,
      settings: settings,
      config: config,
      notifier: alertNotifier ?? AlertNotifier.forPlatform(),
      resolve: (deviceId, sample) => alertThresholdsFor(
        devices,
        deviceId,
        facts: facts,
        liveSample: sample,
        liveDeviceId: deviceId,
        // design 0103: a SECONDARY link's frame is judged with that unit's
        // saved class, not the primary's resolved one. `multiLink` is null in
        // a normal build, so this reads `connection.resolvedClass` as before.
        liveClass: (multiLink?.isOnlineFor(deviceId) ?? false)
            ? multiLink!.classFor(deviceId)
            : connection.resolvedClass,
      ),
    );
    // Holds no resources until its gate opens; see [GpsSpeedController].
    final speed = GpsSpeedController();
    // Same contract; see [GForceController].
    final gforce = GForceController();
    // One judgement about link freshness, two presentations: the dashboard's
    // stale banner and the ongoing notification. Wired here because it is the
    // only place both controllers exist (design 0038 §5.5).
    connection.bindTelemetryHealth(telemetry);
    // design 0080 P3 §3.3: every decoded frame reaches the evaluator, and only
    // through here. Wired at the composition root for the line above's reason —
    // it is the only place both objects exist — and it is what turns two merged
    // branches of dead code into a feature.
    telemetry.bindAlerts(alerts);
    // The phone's speed reaches recorded history here and nowhere else
    // (design 0042 §3.9). Wired at the composition root for the same reason as
    // the line above: it is the only place both controllers exist, and neither
    // has to learn about the other's domain to be tested.
    telemetry.bindSpeedEstimates(speed.estimates);
    // …and its acceleration with it (design 0044 §3.5). Separate stream, same
    // reasoning: the recorded value is the estimator's raw slope, so what the
    // analyst reads and what the rider saw come from one source.
    telemetry.bindAccelEstimates(speed.accelEstimates);
    // …and the G meter's own two components (design 0045 §3.7). A third stream
    // rather than a field on either of the others, for design 0044's reason
    // applied once more: the three series have different lifetimes, and a
    // minute that measured speed but no G must record the one and leave the
    // other null.
    telemetry.bindGForceEstimates(gforce.estimates);

    // Prime the persisted controllers before the first frame.
    await Future.wait(
        [settings.load(), devices.load(), facts.load(), vehicles.load()]);
    // 連線節奏 (schema v31): in force before the first link comes up.
    BleService.connectionPriority = BleService.priorityFor(settings.linkPace);

    // design 0060 §3.3. After the loads: taking the unit back honours
    // 自動重連 and compares the link with the saved address. Before multi-link
    // loads: that unit is then the primary's target already, and no other link
    // picks it up. Nothing can connect before this point, so no link event is
    // missed. A null arm (the ordinary launch) returns without touching
    // anything.
    connection.restoreArm(restoredArm);

    // design 0103 — only in a multi-link build. Created after the saved
    // devices are loaded, so its first reconcile sees them.
    if (multiLink != null) {
      connection.bindMultiLink(multiLink);
      // design 0113: a new install starts with the switch on (the database
      // was just created); an upgrade keeps what the user had. Only for the
      // database opened HERE — production never injects one
      // (`bootstrap.dart`),
      // and a caller that does owns its own setup, the switch included.
      if (appDatabase == null && db.createdFresh) {
        await multiLink.enableForNewInstall();
      }
      await multiLink.load();
    }
    // The links iOS kept when it ended the last process. After multi-link has
    // loaded: it takes its share of them.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      connection.watchKeptLinks();
    }

    // 🔴 The G meter's ONLY input. It holds no persistence of its own (see
    // [GForceController]), so the stored switch and matrix reach it here and
    // nowhere else — once now, and again on every settings write. Forgetting
    // either half fails CLOSED: the card never appears and Settings reports
    // "not calibrated", which is wrong but visible, rather than a calibration
    // that works until the next unrelated settings change.
    gforce.applySettings(settings.settings);
    settings.addListener(() => gforce.applySettings(settings.settings));

    // Apply the retention window once per launch. The window is measured in
    // days, so there is no reason to prune more often than this —
    // and doing it on every write would be pure I/O for no benefit.
    pending.add(settings.pruneHistory());

    return AppServices._(
      appDb: db,
      ble: bleService,
      historyRepo: historyRepo,
      deviceRepo: deviceRepo,
      deviceFactsRepo: deviceFactsRepo,
      settingsRepo: settingsRepo,
      logRepo: logRepo,
      autoConnectArmRepo: autoConnectArmRepo,
      restoredArm: restoredArm,
      selfCheckRepo: selfCheckRepo,
      settings: settings,
      devices: devices,
      facts: facts,
      connection: connection,
      telemetry: telemetry,
      speed: speed,
      gforce: gforce,
      alerts: alerts,
      multiLink: multiLink,
      vehicleRepo: vehicleRepo,
      vehicles: vehicles,
      pending: pending,
      appBuild: env.build,
      platform: env.platform,
    );
  }

  /// Tear everything down (BLE → pending writes → controllers → DB).
  ///
  /// The order matters at both ends. Disposing the BLE service FIRST stops the
  /// event sources, so nothing new can be queued; draining [pending] then
  /// waits for the writes already in flight — and those writes need the
  /// controllers still alive: `DeviceController.touch`/`setProductClass`
  /// finish with `load()` → `notifyListeners()`, which on a disposed
  /// ChangeNotifier is a "used after being disposed" error. That is why the
  /// controllers come AFTER the drain, not before it (found 2026-08-04; the
  /// old order was controllers-first, which was safe only while no test or
  /// runtime path had a write in flight at teardown).
  ///
  /// 🔴 "No controller's own `dispose()` queues a write" stopped being true on
  /// 2026-08-13. Design 0060 hangs the deletion of the `autoconnect_arm` row on
  /// `_cancelAutoConnectWatchdog`, which `ConnectionController.dispose()` calls
  /// — and that is deliberate, because a `dispose` that runs is precisely the
  /// evidence that this shutdown was orderly (ruling (c) of 2026-08-13). So
  /// there is now a SECOND drain, after the controllers and before the close.
  /// Without it that delete would resume against a closed database and raise
  /// the exact `DatabaseException(error database_closed)` [PendingWrites] was
  /// built to end.
  ///
  /// 🔴 Closing before the drain is what produced the intermittent
  /// `DatabaseException(error database_closed)` — a two-step `insertLog`
  /// resuming after `close()`. See [PendingWrites] for the full trace. That
  /// invariant (drain before close) is unchanged.
  ///
  /// The drain is bounded: if a write wedges we close anyway rather than hang
  /// shutdown forever. Its result is deliberately ignored here — there is no
  /// remedy at this point and nowhere left to report to, since the log sink is
  /// the database we are about to close.
  Future<void> dispose() async {
    // design 0103: the secondary links are event sources too — stop them with
    // the primary, before the drain.
    multiLink?.dispose();
    await ble.dispose();
    // 🔴 FLUSH, THEN DRAIN, THEN CLOSE — and the order is the whole point
    // (design 0061 T7e). History rows are buffered for ~10 seconds before they
    // are committed, so at this instant up to ten seconds of the user's data
    // exists only in a Dart list. `drain()` cannot wait for a write that has
    // not been STARTED — [PendingWrites] tracks futures, it does not schedule
    // them — so without this line those rows would be dropped by a shutdown
    // that otherwise looks completely orderly.
    //
    // ⚠️ It also raises the stakes on the drain's 5 s budget, which used to be
    // unreachable (one write a minute) and now has real work behind it. If it
    // expires we close anyway, on purpose (see below); flushing first is what
    // makes that the rare case rather than the normal one.
    telemetry.flushPendingHistory();
    await pending.drain();
    telemetry.dispose();
    connection.dispose();
    speed.dispose();
    gforce.dispose();
    // After [telemetry], which is what feeds it: a frame arriving between the
    // two would reach a disposed ChangeNotifier.
    alerts.dispose();
    vehicles.dispose();
    devices.dispose();
    // After the drain for [devices]' reason: `record()` finishes with
    // `load()` -> `notifyListeners()`, and the connection controller queues
    // those writes without awaiting them.
    facts.dispose();
    settings.dispose();
    // The second drain (see above): `connection.dispose()` deletes the
    // `autoconnect_arm` row, and that write is registered, not awaited.
    await pending.drain();
    await appDb.close();
  }
}
