// Start-up: opens the data layer, wires the controllers and runs the app. The
// switches a private build may turn on are parameters here, off by default.
// Moved out of main.dart unchanged (design 0118 M4); main.dart exports it.

import 'dart:async';

import 'package:flutter/material.dart';

import '../ble/ble.dart';
import '../config/app_config.dart';
import '../config/control_features.dart';
import '../data/data.dart';
import '../models/models.dart';
import '../protocol/protocol.dart';
import '../state/state.dart';
import '../ui/startup_failure.dart';
import '../ui/util/orientation_policy.dart';
import 'app.dart';

/// Composition-root wrapper. The OPEN build calls this with defaults —
/// [NoopMetadataParser] (decodes no closed selectors) and no device-info panel —
/// so its behaviour is identical to before the seam existed. A CLOSED `main()`
/// (private repo) calls `bootstrap(parser: …, deviceInfoPanelBuilder: …)` to
/// inject its own parser + UI panel without forking this shell.
///
/// - [parser]: device-metadata parser threaded to [BleService] via
///   [AppServices.create]. Open default = [NoopMetadataParser].
/// - [profiles]: the protocols [BleService] may speak (design 0099), threaded
///   the same way. Open default = null = RCE only.
/// - [deviceInfoPanelBuilder]: optional closed-side panel builder. Null on the
///   open build (no panel; the open app never reads [DeviceMetadata] content).
/// - [allowCutOff]: offer 斷電 on an identified smart battery or black box
///   (design 0104 / 0108).
/// - [allowLock]: offer 上鎖 (anti-theft) on the same units (design 0108).
///   Open default = false, like [allowCutOff].
///   Open default = false — the community build offers release only. Published
///   as [ControlFeatures]; it is NOT part of [config], which carries no
///   behaviour.
/// - [config]: per-edition branding (design 0092). Open default =
///   [AppConfig.open], so this build says exactly what it said before the
///   parameter existed. It carries NO behaviour — see the header of
///   `config/app_config.dart` for what may and may not live in it.
Future<void> bootstrap({
  MetadataParser parser = const NoopMetadataParser(),
  WidgetBuilder? deviceInfoPanelBuilder,
  AppConfig config = AppConfig.open,
  List<DeviceProfile>? profiles,
  bool allowCutOff = false,
  bool allowLock = false,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final controls = ControlFeatures(cutOff: allowCutOff, lock: allowLock);
  // design 0060 §3.8 (FB-67, Phase 2 "B"): opt into CoreBluetooth state
  // restoration HERE, and nowhere else. See [BleService.enableStateRestoration]
  // for why this is the only line in the app where the option can still take
  // effect — the next thing to touch flutter_blue_plus is
  // `ConnectionController`'s constructor, inside `AppServices.create` below,
  // and that is what builds the CBCentralManager the option is read by.
  //
  // The outcome is held rather than logged: the log lives in a database that is
  // not open yet. It is written a few lines further down, beside `cold-start:`.
  final restoreLine = await configureBleStateRestoration();
  // design 0105 P1: the orientation comes from ONE policy. Before the
  // settings exist it knows only the window size — portrait on a phone,
  // exactly the lock every earlier build applied here; landscape allowed on a
  // window whose shortest side is ≥ 600 dp (Q3 = A). The user's 「允許橫式畫面」
  // is folded in by [_OpenSmartBattAppState] once the settings have loaded.
  await OrientationPolicy.apply();

  // Composition root: open DB, build repos + BLE service, wire controllers.
  //
  // This runs BEFORE runApp(), so a failure here (failed migration, corrupt
  // file, downgraded install) would otherwise be a blank screen with no message
  // and no way to export the diagnostic log — it lives in the DB that will not
  // open. Fall back to a screen that says what happened instead.
  final AppServices services;
  try {
    services = await AppServices.create(
        parser: parser, config: config, profiles: profiles);
  } catch (e) {
    runApp(
      StartupFailureApp(
        error: e,
        config: config,
        onRetry: () => bootstrap(
          parser: parser,
          deviceInfoPanelBuilder: deviceInfoPanelBuilder,
          config: config,
          profiles: profiles,
          allowCutOff: allowCutOff,
          allowLock: allowLock,
        ),
      ),
    );
    return;
  }

  // design 0060 §3.5 (FB-67): one line per launch, written as soon as there is
  // a database to write it to.
  //
  // 🔑 The value is not only the arm. "This launch was a cold start" was, until
  // this line, recorded nowhere at all — FB-67 had to infer it from four
  // lifecycle lines being ABSENT, which is a reconstruction rather than a fact,
  // and it is the single number design 0060's open questions (Q3–Q5) need from
  // the field. `armed=none` is therefore just as much the point as `armed=…`.
  //
  // In `bootstrap()` and not in [AppServices.create]: no test calls
  // `bootstrap()`, so this cannot alter what any of the 37 suites built on
  // `create()` see in their diagnostic log (design 0060 §6 R4).
  services.logRepo
      .insertLog(
        LogEntry.event(
          formatColdStartLine(
            appBuild: services.appBuild,
            arm: services.restoredArm,
            now: DateTime.now(),
          ),
        ),
      )
      .ignore();
  // …and what state restoration did, from the call made before the DB existed.
  // These two lines together are the ONLY evidence design 0060 Q3 has for
  // "does restoration actually happen in the field, and how often": count
  // `restore:` against `armed=` across a fortnight of captures.
  services.logRepo.insertLog(LogEntry.event(restoreLine)).ignore();

  // Capture runtime errors into the diagnostic log so users can export them
  // from the phone alone (Settings → 診斷 → 匯出診斷日誌), no PC needed.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    services.logRepo
        .insertLog(
          LogEntry.event('FlutterError: ${details.exceptionAsString()}'),
        )
        .ignore();
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    // Returning true below marks the error handled, which also stops the
    // engine printing it — so without this line a release build's uncaught
    // errors reach the diagnostic log and nothing else, and a tester reading
    // logcat sees a tap that "did nothing" (2026-11-14 rescan report).
    debugPrint('Uncaught: $error\n$stack');
    services.logRepo.insertLog(LogEntry.event('Uncaught: $error')).ignore();
    return true;
  };

  runApp(
    OpenSmartBattApp(
      services: services,
      deviceInfoPanelBuilder: deviceInfoPanelBuilder,
      config: config,
      controls: controls,
    ),
  );
}

/// Turn on CoreBluetooth state restoration and say what happened, without ever
/// being able to stop the app from starting (design 0060 §3.8 / §6).
///
/// 🔴 The `try` is the point. `main.dart:59-71` reserves `StartupFailureApp` for
/// the database failing to open — the one failure that takes the diagnostic log
/// down with it — and a BLE OPTION not being settable is nothing of the kind: on
/// a desktop host, in a test, or on any platform without the plugin, the call
/// simply has nobody to answer it. An app that refuses to launch because an
/// iOS-only optimisation could not be enabled would be a worse bug than the one
/// design 0060 is fixing.
///
/// Returns the line to write once there is a log to write it to. [setOptions] is
/// injectable so both branches are testable; the default is the real call.
@visibleForTesting
Future<String> configureBleStateRestoration({
  Future<void> Function()? setOptions,
}) async {
  try {
    await (setOptions ?? BleService.enableStateRestoration)();
    return 'restore: setOptions(restoreState: true) ok';
  } catch (e) {
    return 'restore: setOptions(restoreState: true) failed=$e';
  }
}
