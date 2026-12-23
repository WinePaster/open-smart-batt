import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ble/ble.dart';
import 'config/app_config.dart';
import 'config/control_features.dart';
import 'data/data.dart';
import 'demo/demo.dart';
import 'models/models.dart';
import 'protocol/protocol.dart';
import 'state/state.dart';
import 'theme/app_theme.dart';
import 'ui/alerts/alert_settings_page.dart';
import 'ui/demo/demo_ui.dart';
import 'ui/devices/device_detail_page.dart';
import 'ui/devices/devices_page.dart';
import 'ui/history/history_screen.dart';
import 'ui/home/home_editor_page.dart';
import 'ui/home/home_page.dart';
import 'ui/home/home_visibility_gate.dart';
import 'ui/home/power_bank_exclusive_dialog.dart';
import 'ui/settings/settings_screen.dart';
import 'ui/startup_failure.dart';
import 'ui/util/orientation_policy.dart';
import 'ui/util/update_check.dart';
import 'ui/util/wide_layout.dart';
import 'ui/vehicles/vehicle_ui.dart';
import 'ui/widgets/landscape_max_width.dart';

/// Open-build entry point: boots with the default no-op metadata seam.
/// `OSB_CHANNEL` selects the distribution channel (see [AppConfig.forChannel]);
/// unset, this is exactly the build it always was.
Future<void> main() => bootstrap(
  config: AppConfig.forChannel(const String.fromEnvironment('OSB_CHANNEL')),
);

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

/// Root app. Provides the state controllers via [MultiProvider] and owns the
/// [AppServices] lifecycle (disposed when the app is torn down).
class OpenSmartBattApp extends StatefulWidget {
  const OpenSmartBattApp({
    super.key,
    required this.services,
    this.deviceInfoPanelBuilder,
    this.config = AppConfig.open,
    this.controls = ControlFeatures.none,
  });

  final AppServices services;

  /// Device-state controls beyond the community set (design 0104). Published
  /// as `Provider<ControlFeatures>`; [ControlFeatures.none] on the open build.
  final ControlFeatures controls;

  /// This build's branding (design 0092). Published to the subtree via
  /// [AppConfigScope] so screens do not each need it threaded down.
  final AppConfig config;

  /// Closed-side "device info" panel builder, or null on the open build (no
  /// panel). Held here so a closed composition
  /// root can surface it without forking the shell; the open build never sets it.
  final WidgetBuilder? deviceInfoPanelBuilder;

  @override
  State<OpenSmartBattApp> createState() => _OpenSmartBattAppState();
}

class _OpenSmartBattAppState extends State<OpenSmartBattApp>
    with WidgetsBindingObserver {
  /// Debounces `inactive` before it is allowed to close the GNSS gate. See
  /// [SpeedLifecycleGate] — the short version is that a notification banner is
  /// not the user leaving.
  late final SpeedLifecycleGate _speedLifecycle;

  /// The same debounce for the accelerometer streams (design 0045 §3.5, "the
  /// same shape as 0042 §3.4"). A SECOND instance rather than one gate driving
  /// both, because each owns a timer and cancelling one must not cancel the
  /// other's.
  late final SpeedLifecycleGate _gForceLifecycle;

  @override
  void initState() {
    super.initState();
    _speedLifecycle = SpeedLifecycleGate(
      setAppResumed: widget.services.speed.setAppResumed,
    );
    _gForceLifecycle = SpeedLifecycleGate(
      setAppResumed: widget.services.gforce.setAppResumed,
    );
    WidgetsBinding.instance.addObserver(this);
    // design 0105 P1: fold the stored 「允許橫式畫面」 into the orientation
    // policy now, and again whenever it is written. `AppServices.create` has
    // already awaited `settings.load()`, so this is the real value.
    widget.services.settings.addListener(_applyOrientationPolicy);
    _applyOrientationPolicy();
  }

  /// Forward the setting to [OrientationPolicy] (design 0105 P1). Cheap and
  /// idempotent: the policy sends nothing when the resulting set is unchanged,
  /// so the many unrelated settings writes cost nothing here.
  void _applyOrientationPolicy() {
    unawaited(OrientationPolicy.apply(
      userAllowsLandscape: widget.services.settings.allowLandscape,
    ));
  }

  /// The window changed size — a split-screen resize, a foldable opening, or
  /// the first real metrics arriving after `bootstrap()` saw a zero-sized view.
  /// The policy's shortest-side test may now answer differently (design 0105
  /// P1); a plain rotation leaves the shortest side alone and sends nothing.
  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    unawaited(OrientationPolicy.apply());
  }

  /// Record foreground/background transitions into the diagnostic log.
  ///
  /// Diagnosing the 2026-07-27 reports took reconstructing "the OS suspended
  /// the app" from a hole in the per-minute frame counts plus the 2× backlog
  /// burst on resume. One line here turns that inference into a fact the log
  /// states outright — and it is the difference between a stall the user can
  /// explain and a "the app randomly stopped updating" report.
  ///
  /// Leaving the foreground also PERSISTS the minute currently being averaged.
  /// A lifecycle event is the right hook precisely because it is the moment
  /// control may be lost; a periodic flush would instead chop a minute into
  /// several rows and destroy the one-row-per-minute meaning. The app may not
  /// get another turn: a suspension that
  /// ends in the OS reclaiming the process produces no disconnect event, and
  /// the partial minute used to die with it — a 2026-07-28 capture lost its
  /// last 37 seconds exactly this way.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.services.connection.logAppLifecycle(state.name);
    // GPS is foreground-only (design 0042 §3.4 / N1). Unlike the BLE link,
    // which design 0039 deliberately keeps alive in the background, a location
    // stream buys nothing while nobody can see the number — and it is the one
    // permission a battery app has to justify.
    //
    // Through [SpeedLifecycleGate] rather than
    // `setAppResumed(state == resumed)`: `inactive` also fires for a
    // notification banner, the app switcher and the system permission dialog
    // this feature's own consent flow raises. See that class for why treating
    // those as "left the foreground" empties the card and probably costs MORE
    // battery than it saves.
    _speedLifecycle.onLifecycle(state);
    // The accelerometer costs far less than GNSS, but G4's rule is about
    // whether screens are counted, not about how much each one costs — and a
    // sensor stream running for a card nobody can see is the same defect either
    // way.
    _gForceLifecycle.onLifecycle(state);
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        widget.services.telemetry.flushPendingHistory();
      case AppLifecycleState.resumed:
        // The sentence above is why this branch cannot stay empty: if the OS
        // took the link while we were away it said nothing, so `ready` on
        // resume is a claim. Ask the device, and hold the answer to a deadline
        // (design 0039 §3.1).
        widget.services.connection.onAppResumed();
        // 🔵 design 0080 §6.2 — the same argument for the notification
        // permission. 「前往設定」 sends the user to the system settings, and
        // what they do there is invisible from inside the app; without this,
        // someone who granted it comes back to a screen still calling them
        // refused. Gated on the feature being on, for [AlertPermission.unknown]'s
        // reason: on iOS an un-asked permission reads the same as a refused one.
        if (widget.services.settings.settings.alertsEnabled) {
          unawaited(widget.services.alerts.refreshPermission());
        }
      case AppLifecycleState.inactive:
        break;
    }
    super.didChangeAppLifecycleState(state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.services.settings.removeListener(_applyOrientationPolicy);
    // Before the services go: its timer's callback drives one of them.
    _speedLifecycle.dispose();
    // Fire-and-forget teardown of streams / BLE link / DB on app exit.
    unawaited(widget.services.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.services;
    // design 0092: branding is published ABOVE the MaterialApp, so
    // `AppConfigScope.of` answers from any screen without each one having it
    // threaded through its constructor.
    return AppConfigScope(
      config: widget.config,
      child: MultiProvider(
        providers: [
          // Services the UI may read directly (history/log/CSV export, raw BLE).
          Provider<AppServices>.value(value: s),
          Provider<BleService>.value(value: s.ble),
          Provider<HistoryRepo>.value(value: s.historyRepo),
          Provider<DeviceRepo>.value(value: s.deviceRepo),
          Provider<SettingsRepo>.value(value: s.settingsRepo),
          Provider<LogRepo>.value(value: s.logRepo),
          Provider<ControlFeatures>.value(value: widget.controls),
          // Controllers (lifecycle owned by AppServices, hence .value).
          ChangeNotifierProvider<SettingsController>.value(value: s.settings),
          ChangeNotifierProvider<DeviceController>.value(value: s.devices),
          // design 0057. Every consumer looks it up as `DeviceFactsController?`,
          // which provider resolves to null where it is absent — a screen that
          // does not get one falls back to exactly the pre-0057 behaviour rather
          // than throwing, and no test harness has to learn about a table it is
          // not testing.
          ChangeNotifierProvider<DeviceFactsController>.value(value: s.facts),
          ChangeNotifierProvider<ConnectionController>.value(value: s.connection),
          ChangeNotifierProvider<TelemetryController>.value(value: s.telemetry),
          ChangeNotifierProvider<GpsSpeedController>.value(value: s.speed),
          ChangeNotifierProvider<GForceController>.value(value: s.gforce),
          // design 0080 P3. Watched by the device page's event banner, the
          // per-device warning screen and the Settings card — and, unlike the two
          // above, it is also what a notification tap arrives through.
          ChangeNotifierProvider<AlertController>.value(value: s.alerts),
          // design 0106 — the vehicles. Registered in every build: empty until
          // a car exists, and nothing reads it before Phase 4's screens.
          ChangeNotifierProvider<VehicleController>.value(value: s.vehicles),
          // design 0103 — registered only in a multi-link build; every reader
          // first checks `ConnectionController.multiLink != null`.
          if (s.multiLink != null)
            ChangeNotifierProvider<MultiLinkController>.value(
                value: s.multiLink!),
        ],
        // Rebuild MaterialApp when the theme preference changes.
        child: Consumer<SettingsController>(
          builder: (context, settings, _) => MaterialApp(
            title: widget.config.appName,
            debugShowCheckedModeBanner: false,
            // Real light / dark themes (DEFAULT light); `auto` follows the OS.
            // 🔴 These are no longer constant across the app's life: picking an
            // accent rebuilds both, which is what repaints the tree. That is the
            // intended cost — a colour change that did not repaint would be a
            // colour change nobody could see.
            theme: AppTheme.light(accent: _accentOf(settings)),
            darkTheme: AppTheme.dark(accent: _accentOf(settings)),
            themeMode: _themeModeOf(settings.themeMode),
            // i18n wiring -------------------------------------------------------
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            locale: _localeOf(settings.lang), // null => follow device locale
            // -------------------------------------------------------------------
            home: RootShell(
              deviceInfoPanelBuilder: widget.deviceInfoPanelBuilder,
            ),
            // Global font bump on top of the user's system text scale, chosen
            // by the text-size setting (2026-11-13): Large = OS ×
            // [AppTheme.baseTextScale], today's rendering and the default;
            // Small = the OS scale alone. The factor is published through
            // [AppTextScaleScope] beside the MediaQuery it went into, because
            // the dashboard has to divide exactly that factor back out to tell
            // how much the USER enlarged text (see AppTheme.gaugeDiameter).
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              final size = settings.textSize;
              return AppTextScaleScope(
                factor: AppTheme.appTextScaleFor(size),
                child: MediaQuery(
                  data: mq.copyWith(
                    textScaler:
                        AppTheme.applyAppTextScale(mq.textScaler, size),
                  ),
                  // design 0097 §3.5 — above the navigator, so every route
                  // carries it while a demo unit is linked.
                  child: DemoBannerFrame(child: child!),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// The accent set a stored id names (design 0064).
  ///
  /// 🔑 An unknown or absent id resolves to amber, and that one fallback
  /// carries the whole upgrade story: a phone that has never seen the setting,
  /// and a phone holding a set some future build withdrew, both land on the
  /// look they already had rather than on an error.
  static AccentTheme _accentOf(SettingsController s) =>
      AccentTheme.byId(s.settings.accentThemeId) ?? AccentTheme.amber;

  /// Maps the persisted [AppThemeMode] to Flutter's [ThemeMode].
  static ThemeMode _themeModeOf(AppThemeMode m) => switch (m) {
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
    AppThemeMode.auto => ThemeMode.system,
  };

  /// Maps the persisted [AppLang] to a [Locale]. `null` => follow the device
  /// locale (resolved against [AppLocalizations.supportedLocales]).
  static Locale? _localeOf(AppLang lang) => switch (lang) {
    AppLang.system => null,
    AppLang.zhHant => const Locale('zh'), // zh-Hant (only Chinese shipped)
    AppLang.en => const Locale('en'),
  };
}

// ---------------------------------------------------------------------------
// Root shell: brand app bar + bottom nav (Home / Devices / History / Settings)
// and the one-time community disclaimer gate.
// ---------------------------------------------------------------------------

/// The four bottom-nav destinations (design 0046 §3.1: 主頁 / 裝置 / 歷史 / 設定).
///
/// 🔴 `dashboard` is gone as a DESTINATION, not as a screen. Until design 0046
/// the first tab was `_Tab.dashboard` — labelled "裝置" / "Devices" on screen,
/// which is why the owner described the app as opening on "the device page"
/// while the code called it the dashboard. That name now belongs to the LIST
/// ([DevicesPage]); the dashboard itself moved one level down, into the
/// per-device detail page. An upgrading user therefore finds the same word
/// pointing at a different screen, which is a silent semantic swap and belongs
/// in the release note (design 0046 §1.3).
enum _Tab { home, devices, history, settings }

// The bottom bar's three per-tab lookups (design 0063). They exist because the
// destinations are no longer a fixed literal list — advanced mode drops 主頁 —
// so label and icon have to be answerable for a _Tab rather than written at a
// position.
//
// 🔑 Exhaustive `switch` with no wildcard, on purpose and following
// `phoneModuleAvailable`'s precedent: a fifth tab must fail to COMPILE here
// rather than inherit a placeholder icon from a default branch. The same
// argument, one file away.
String _navLabel(AppLocalizations l10n, _Tab t) => switch (t) {
      _Tab.home => l10n.navHome,
      _Tab.devices => l10n.navDevices,
      _Tab.history => l10n.navHistory,
      _Tab.settings => l10n.navSettings,
    };

IconData _navIcon(_Tab t) => switch (t) {
      _Tab.home => Icons.dashboard_outlined,
      _Tab.devices => Icons.list_alt_outlined,
      _Tab.history => Icons.history_outlined,
      _Tab.settings => Icons.settings_outlined,
    };

IconData _navSelectedIcon(_Tab t) => switch (t) {
      _Tab.home => Icons.dashboard,
      _Tab.devices => Icons.list_alt,
      _Tab.history => Icons.history,
      _Tab.settings => Icons.settings,
    };

/// Top-level navigation shell. Replaces the placeholder home: hosts the four
/// screens in an [IndexedStack] (state preserved across tab switches) and shows
/// the startup community disclaimer once on first launch.
class RootShell extends StatefulWidget {
  const RootShell({super.key, this.deviceInfoPanelBuilder});

  /// Forwarded to [SettingsScreen]. Null here, and that is the design: it is an
  /// injection point rather than a feature. A build that carries an extra
  /// device-metadata decoder passes a panel in, so the shared front end stays
  /// one codebase and needs no build flag to omit anything.
  final WidgetBuilder? deviceInfoPanelBuilder;

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  // Design 0046 R3, which overturns design 0034 G4 on the owner's ruling: the
  // app opens on the home grid rather than on one device's dashboard.
  //
  // 🔴 Design 0063 narrows that to PERSONAL mode, and the initial value here is
  // no longer the whole story — [initState] folds the mode in before the first
  // build. It is not merely a preference: in advanced mode `home` is not in
  // [_visibleTabs], so `indexOf` returns -1 and [NavigationBar]'s constructor
  // assert fires. See [_visibleTabs].
  _Tab _tab = _Tab.home;
  // Bumped on each switch to 歷史 to force a reload. Since the 2026-12-24
  // review the screen is not mounted at all on other tabs, so this is what
  // still remounts it when 歷史 is tapped while already showing.
  int _historyEpoch = 0;

  /// The settings, captured in [initState] so [dispose] can detach the listener
  /// without touching a possibly-deactivated element tree — the same shape
  /// `devices_page.dart` uses for [ConnectionController].
  late final SettingsController _settings;

  /// design 0080 §3.4.1 — notification taps, captured here because this shell
  /// owns the only [Navigator] that outlives them.
  late final AlertController _alerts;
  StreamSubscription<String>? _alertTapSub;

  /// Personal or advanced (design 0063). Mirrored into this State rather than
  /// read from [_settings] in `build`, so that [_onSettingsChanged] can see the
  /// PREVIOUS value and tell an actual mode change apart from the many other
  /// notifications a settings write produces.
  late AppMode _mode;

  /// The tabs the bottom bar offers, in order — the SINGLE derived source for
  /// both the selected index and the tap mapping (design 0063 §3.4).
  ///
  /// 🔴 Personal has four, advanced has three, and `_Tab.index` therefore stops
  /// being the menu position. Three call sites used to assume they were the
  /// same number; if a fourth ever wants it, it comes through here.
  ///
  /// 🔴 **The `IndexedStack` children do NOT follow this list.** Its `index` is
  /// still `_tab.index`, the list is still FOUR long, and that is deliberate:
  /// removing a child would shift every later page's index AND throw away the
  /// tab state the stack was chosen to preserve (see the note at the top of
  /// this section). Visibility is a property of the MENU, not of the content.
  ///
  /// ⚠️ ~~The cost of that choice, stated rather than hidden: in advanced mode
  /// [HomePage] stays mounted and keeps rebuilding, offstage, forever.~~
  ///
  /// 🔴 **Amended 2026-08-15 (owner ruling). That cost is no longer paid, and
  /// the rule above is narrower than it first read.** §3.4 forbade REMOVING a
  /// child, for two reasons that are both about the list getting shorter. The
  /// home SLOT therefore stays — but in advanced mode it holds a
  /// `SizedBox.shrink()` instead of a [HomePage] (see the `build` method).
  ///
  /// The measurement that prompted it, from the source rather than a profiler:
  /// `IndexedStack` paints only the selected child, so the offstage grid never
  /// repainted — but it BUILT and LAID OUT, and `home_tiles.dart` holds
  /// `context.watch<TelemetryController>()` in two places, a controller that
  /// notifies on every sample. So an unreachable page was rebuilding at
  /// telemetry rate for as long as the app ran with a unit connected.
  ///
  /// 🔑 What is given up: the grid's scroll offset resets when the user returns
  /// to personal mode. That is a rare, deliberate action on a page they could
  /// not see a moment ago — a different thing from losing it on every tab
  /// switch, which is what this rule was written to prevent.
  List<_Tab> get _visibleTabs => [
        if (_mode == AppMode.personal) _Tab.home,
        _Tab.devices,
        _Tab.history,
        _Tab.settings,
      ];

  /// Full-screen mode: hide THIS APP's AppBar and NavigationBar (design 0062,
  /// FB-76). Not the system status bar — the reporter's "headbar / menubar"
  /// was clarified by the owner to mean our own chrome, which is why nothing
  /// here touches [SystemChrome]. Android and iOS therefore behave identically.
  ///
  /// 🔴 Deliberately NOT persisted (design 0062 Q2, ruled 不存). It lives in
  /// this State and nowhere else, so a user who cannot find the way out always
  /// has a fourth exit: kill the app and reopen it. That is also why no DB
  /// migration and no export-header field belong to this feature (Q3 moot).
  bool _immersive = false;

  /// Keeps the four pages' state when a rotation or full screen moves them to
  /// a different parent — see [_buildContent].
  final GlobalKey _contentKey = GlobalKey(debugLabel: 'shell-content');

  @override
  void initState() {
    super.initState();
    _settings = context.read<SettingsController>();
    _mode = _settings.mode;
    // 🔴 Folded BEFORE the first build, not after it. In advanced mode `home`
    // is not a destination, so a first frame built with `_tab == _Tab.home`
    // would hand [NavigationBar] a `selectedIndex` of -1 — its constructor
    // asserts `0 <= selectedIndex < destinations.length` (Flutter 3.44.4,
    // `material/navigation_bar.dart:123`), which is a hard crash in a debug
    // build and an unhighlighted bar in a release one.
    //
    // This is a real stored value and not a pre-load default: `AppServices`
    // awaits `settings.load()` before the app is built at all
    // (`app_services.dart`), which is the same guarantee `devices_page.dart`
    // relies on for its initial tab.
    //
    // Advanced mode lands on 裝置 — design 0063 Q10 ruled OUT a separate
    // start-tab setting, so the mode implies it: the first tab that exists.
    if (_mode == AppMode.advanced) _tab = _Tab.devices;
    // Runtime switching. `addListener` rather than `context.watch` in `build`,
    // because the response to a mode change is not just a repaint: it may have
    // to MOVE the user, and that has to go through `_setTab` (see its doc) so
    // the GNSS/accelerometer gate is resynced. A `build`-time fold would need a
    // `setState` from `didChangeDependencies`, which this codebase has no
    // precedent for, and would still have to render one frame at index -1.
    _settings.addListener(_onSettingsChanged);
    // 🔵 design 0080 §3.4.1 (ruling Q2). The notification carries no action
    // buttons, so the TAP has to land somewhere the user can actually do
    // something: that unit's warning settings, with its device page underneath
    // so Back goes where they expect. Ruling Q2 accepted "unlock → open → find
    // the screen" as the cost of dropping the buttons and paid it down here.
    _alerts = context.read<AlertController>();
    _alertTapSub = _alerts.onNotificationTapped.listen(_openAlertSettings);
    // After first frame: disclaimer (once) then a silent GitHub update check.
    WidgetsBinding.instance.addPostFrameCallback((_) => _startup());
  }

  /// 🔴 This State had NO `dispose` before design 0063 — it owned nothing that
  /// needed releasing. It does now: a listener left on a [ChangeNotifier] that
  /// outlives the shell keeps this State alive and calls `setState` on a
  /// defunct element.
  @override
  void dispose() {
    _settings.removeListener(_onSettingsChanged);
    unawaited(_alertTapSub?.cancel());
    super.dispose();
  }

  /// Open [deviceId]'s warning settings, with its device page beneath it.
  ///
  /// Two pushes rather than one: landing on the settings screen with the tab bar
  /// behind it would make Back drop the user somewhere they never were. The
  /// device page is where a notification about a device belongs, and the
  /// settings screen is what they came to change.
  void _openAlertSettings(String deviceId) {
    if (!mounted) return;
    final nav = Navigator.of(context);
    // Back to the shell first: a tap can arrive while some other route is
    // already pushed (the user was reading history when the phone buzzed), and
    // stacking a third and fourth route on top of that is how a user ends up
    // pressing Back five times.
    nav.popUntil((r) => r.isFirst);
    _setTab(_Tab.devices);
    _openDetail(deviceId);
    unawaited(nav.push(MaterialPageRoute<void>(
      builder: (_) => AlertSettingsPage(deviceId: deviceId),
    )));
  }

  /// React to a settings write. Only the mode is of interest here; every other
  /// field is watched by whoever draws it.
  void _onSettingsChanged() {
    final mode = _settings.mode;
    if (mode == _mode) return;
    setState(() => _mode = mode);
    // 🔴 Through `_setTab`, never `setState(() => _tab = …)`. That shortcut is
    // exactly the bypass its doc comment describes, and it is not a style
    // preference: `_syncDashboardVisible()` runs OUTSIDE the setState closure,
    // so a direct assignment leaves gate condition 3 believing the home grid is
    // on screen — with the IndexedStack keeping the speed card mounted, the
    // GNSS receiver would keep running and speed would keep landing in history
    // for the rest of the session, in a mode whose whole point is that those
    // features are off.
    //
    // Also a correctness requirement rather than a courtesy: leaving `_tab` on
    // `home` while `home` is not in `_visibleTabs` is the -1 assert again.
    if (mode == AppMode.advanced && _tab == _Tab.home) _setTab(_Tab.devices);
  }

  Future<void> _startup() async {
    await _maybeShowDisclaimer();
    if (!mounted) return;
    // A notification that started this process from cold. It is not an event —
    // by the time anything could listen, the tap has already happened — so it
    // is pulled once rather than delivered on [AlertController.onNotificationTapped].
    final launched = await _alerts.takeLaunchPayload();
    if (launched != null && mounted) _openAlertSettings(launched);
    if (!mounted) return;
    // On-launch update step: Android only (iOS updates arrive via TestFlight /
    // the App Store). Owner ruling 2026-12-24 (review Q4): a side-loaded build
    // whose config names a Play listing is told to update from Play and never
    // asks GitHub — `runLaunchUpdateCheck` carries both branches.
    await runLaunchUpdateCheck(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Hand the monitor notification its localized, non-numeric strings. Here
    // rather than in build(): this is the first place l10n is resolved, and it
    // re-fires when the user switches language. The live reading is formatted
    // by the controller from telemetry, so this runs rarely.
    // Gate condition 3 (design 0042 §3.4). It has to come from HERE and cannot
    // be inferred from the subtree: the four screens live in an IndexedStack,
    // so the home grid — and any speed card inside it — stays MOUNTED while the
    // user reads History or Settings. Without this, "a speed card is on screen"
    // would silently mean "the app is running", and the GNSS receiver would
    // stay up on every tab.
    _syncDashboardVisible();
    final l10n = AppLocalizations.of(context);
    final appName = AppConfigScope.of(context).appName;
    context.read<ConnectionController>().setNotificationStrings(
      title: l10n.monitorNotificationTitle(appName),
      titleConnecting: l10n.monitorNotificationTitleConnecting(appName),
      titleStalled: l10n.monitorNotificationTitleStalled(appName),
      stopLabel: l10n.monitorNotificationStop,
      channelName: l10n.monitorChannelName,
      channelDescription: l10n.monitorChannelDescription,
    );
    // design 0103 D7: the multi-link reading line, localized for the same
    // reason as the strings above. No-op in a normal build.
    context
        .read<ConnectionController>()
        .multiLink
        ?.setBodyFormat(l10n.monitorBodyMultiLink);
    // 🔴 design 0080 §5.2 — the warning notifications' text, for the SAME
    // reason as the six lines above and not merely by analogy: a notification
    // is posted from the telemetry path, where there is no `BuildContext` to
    // read `AppLocalizations` from. Pushing it from here is what keeps the
    // strings in the language the user chose IN THE APP, which is independent
    // of the device locale the platform would otherwise use.
    //
    // The two body entries are closures because their numbers are not known
    // yet — the generated method is captured now and called later with the
    // reading of the moment.
    context.read<AlertController>().setNotificationStrings(
          AlertNotificationStrings(
            channelName: l10n.alertsChannelName,
            channelDescription: l10n.alertsChannelDescription,
            overVoltage: l10n.alertsNotificationOverVoltage,
            underVoltage: l10n.alertsNotificationUnderVoltage,
            overTemperature: l10n.alertsNotificationOverTemperature,
            title: l10n.alertsNotificationTitle,
            bodyVolts: l10n.alertsNotificationBodyVolts,
            bodyCelsius: l10n.alertsNotificationBodyCelsius,
          ),
        );
  }

  /// The ONLY way `_tab` may be written after construction.
  ///
  /// 🔴 It is a single entry point because it was not one, and that cost a
  /// bypass: the stale-telemetry banner's "open Settings" callback used to do
  /// its own `setState(() => _tab = _Tab.settings)`. `setState` does not run
  /// `didChangeDependencies`, so [_syncDashboardVisible] never fired and gate
  /// condition 3 stayed true. With the IndexedStack keeping the speed card
  /// mounted (condition 1) and the app resumed (condition 2), the GNSS receiver
  /// kept running — and speed kept landing — while Settings covered the
  /// dashboard. Design 0042 G4 makes that gate the whole battery story.
  ///
  /// The trigger was not exotic: the banner appears whenever telemetry stalls,
  /// which on a moving bike is whenever BLE hiccups.
  ///
  /// Anything that needs to switch tabs calls this. A second `_tab = …` in this
  /// file is a bug, not a shortcut.
  void _setTab(_Tab next) {
    setState(() {
      _tab = next;
      // Full screen is a HOME-tab state (design 0062 §7.1-7). Leaving the tab
      // leaves the mode: the only reason to hide the nav bar is to see more of
      // the grid, and every other tab needs its own chrome to be usable.
      // Placed here rather than beside each caller for the same reason `_tab`
      // itself is written in one place — see the doc comment above.
      _immersive = false;
      // Re-keyed on each switch to 歷史 so it reloads the latest records.
      if (next == _Tab.history) _historyEpoch++;
    });
    // OUTSIDE the setState closure: this notifies a ChangeNotifier, and doing
    // that inside a state update marks other widgets dirty in the middle of one.
    _syncDashboardVisible();
  }

  /// Gate condition 3's TAB half (design 0042 §3.4, re-scoped by design 0046
  /// Step 8c). Before 0046 the only surface that could carry a speed card was
  /// the dashboard tab; now it is the HOME tab, and the device detail page —
  /// a pushed route this shell does not own — reports itself separately through
  /// [GpsSpeedController.setDetailVisible].
  /// Two entry points, one route: the app-bar action and the row at the foot of
  /// the grid. The row exists because the action alone was not findable —
  /// see [HomePage.onEdit].
  /// design 0106: in vehicle mode the grid's edit row edits the CURRENT
  /// vehicle's layout; otherwise the single settings layout, as before.
  void _openHomeEditor() {
    final vehicleId = readVisibleVehicles(context)?.current?.id;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => HomeEditorPage(vehicleId: vehicleId))));
  }

  /// One unit's page, pushed from the shell (home tile, or the pill below).
  ///
  /// The scan does not have to be stopped around this: [DeviceDetailPage]
  /// reports its own visibility and [ConnectionController.setDetailVisible]
  /// pauses the radio off that (W-3, rewired 2026-08-12). It used to be the
  /// pusher's job, which is why this route could only safely be opened from the
  /// devices list.
  /// A home card was tapped. In a multi-link build, opening a power bank's
  /// page while other devices are connected asks first (design 0103 D2); in
  /// every other build this is exactly [_openDetail].
  Future<void> _openDetailFromHome(String deviceId) async {
    final ml = context.read<ConnectionController>().multiLink;
    if (ml != null && ml.shouldPromptForPowerBank(deviceId)) {
      final go = await showPowerBankExclusiveDialog(context, ml);
      if (!go || !mounted) return;
    }
    // Owner ruling 2026-12-24 (review Q10): the home page's empty card can
    // now open an UNSAVED unit, whose only name is the advertised one — so it
    // travels with the push, as from the pill (design 0055 §4.2). A saved
    // unit's page titles itself from its alias first; one saved with an EMPTY
    // alias, opened from its tile while connected, now gets the advertised
    // name instead of its id — what the devices list already passes for it.
    final conn = context.read<ConnectionController>();
    _openDetail(
      deviceId,
      fallbackName:
          conn.connectedDeviceId == deviceId ? conn.connectedDeviceName : '',
    );
  }

  void _openDetail(String deviceId, {String fallbackName = ''}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DeviceDetailPage(
            deviceId: deviceId,
            fallbackName: fallbackName,
            onOpenSettings: _openSettingsFromDetail,
          ),
        ),
      );

  /// "Open Settings" as pressed from INSIDE the pushed device page — today the
  /// dashboard's stale-telemetry banner, which is the only surface that owns
  /// this callback.
  ///
  /// 🔴 The `popUntil` is the whole fix, not tidiness. [DashboardPage] has
  /// lived inside [DeviceDetailPage] since design 0046 R3, and that page is a
  /// PUSHED ROUTE. `_setTab` swaps the IndexedStack page *under* it — so the
  /// banner used to change a screen nobody could see and leave the device page
  /// covering it. Pressing it did nothing observable at all.
  ///
  /// That is the same defect shape as the app-bar pill's dead no-op (see
  /// [_openConnectionTarget]): a control whose entire effect is invisible from
  /// the surface a user actually presses it on. It survived because the
  /// callback is threaded — `nav_shell_test` and `widget_test` both invoked it
  /// with nothing pushed, where the tab switch IS the whole story.
  ///
  /// `popUntil(isFirst)` rather than `pop()`: the destination is "the shell",
  /// not "one route fewer", and it is a harmless no-op when nothing is pushed —
  /// which is the state [DevicesPage] hands this down in.
  ///
  /// Order is pop-then-switch: leave the route, then change what is behind it.
  /// No `mounted` guard is needed or wanted — this runs on the SHELL's state,
  /// the route being returned TO; the pop disposes the page above it, never
  /// this one.
  void _openSettingsFromDetail() {
    Navigator.of(context).popUntil((route) => route.isFirst);
    _setTab(_Tab.settings);
  }

  /// Where the app-bar connection pill goes (ruled 2026-08-12).
  ///
  /// 🔴 Reported by the owner the same day as the unsaved-device defect:
  /// 「點選右上角的藍牙符號按鈕　就沒作用了」. It was not broken — it did the only
  /// thing it had ever done, `_setTab(devices)`, and the user was ALREADY on the
  /// devices tab. A control whose entire effect is a no-op from the surface a
  /// user most often presses it on is a dead control.
  ///
  /// Design 0046 R2 ruled the pill "switches tab instead of covering the page",
  /// and this does not overturn that: R2 was about not throwing a MODAL SHEET
  /// over the dashboard. A device page is a full route with a back affordance —
  /// the same one every row of the list has pushed since design 0055 — and the
  /// list itself keeps its own bottom-nav tab, so no destination is lost.
  ///
  /// 🔑 Stated as a THREE-way rule on purpose, so FB-49 (multi-device, filed
  /// 2026-08-03, blocked behind FB-20) does not have to re-open this ruling:
  ///
  ///   * nothing linked ⇒ the list, exactly as before;
  ///   * exactly one ⇒ that unit's page;
  ///   * more than one ⇒ the list, because "take me to the one I am connected
  ///     to" has no answer when there are three, and a list is the right answer
  ///     to a plural question.
  ///
  /// Today the middle case is simply `connectedDeviceId != null` — the service
  /// is single-connection (`BleService`: `_links` holds 0 or 1, `connect()`
  /// awaits `disconnect()` first), so there is no third case to write yet.
  ///
  /// `connectedDeviceId`, not `isOnline`: it falls back to `_desiredDeviceId`,
  /// so a link that is connecting or between retries goes there too — and that
  /// is the state where the page is worth the most, because the FB-52 stalled
  /// copy and the FB-53 retry button are on it and nowhere else.
  void _openConnectionTarget() {
    final conn = context.read<ConnectionController>();
    final id = conn.connectedDeviceId;
    if (id == null) {
      _setTab(_Tab.devices);
      return;
    }
    // The advertised name travels with the push: for a unit with no saved
    // record — the one this fix is about — it is the only name there is, and
    // the page cannot look it up (design 0055 §4.2).
    _openDetail(id, fallbackName: conn.connectedDeviceName);
  }

  /// Enter / leave full screen (design 0062).
  ///
  /// Does NOT touch [_syncDashboardVisible]: gate condition 3 reads `_tab`, and
  /// full screen never changes the tab. The GNSS receiver and the G-force
  /// stream therefore behave exactly as they do in the normal state — which is
  /// the point, since this mode exists FOR the riding readouts.
  void _setImmersive(bool value) {
    if (_immersive == value) return;
    setState(() => _immersive = value);
  }

  void _leaveImmersive() => _setImmersive(false);

  /// The three exit routes (design 0062 Q1, ruled 「三者都做」).
  ///
  /// 🔴 They are three NECESSARY conditions, not three backups for one another.
  /// Hiding the NavigationBar takes away the user's only way to change tabs, and
  /// this project has already shipped two controls nobody could find — the home
  /// editor button (see [HomePage.onEdit]) and FB-70's 14×14 dp rename pencil.
  /// A third would be the same mistake with a bigger blast radius, so:
  ///
  ///   1. the Android back button / gesture ([PopScope], below);
  ///   2. a PERSISTENT floating button ([_FullscreenExitButton]) — iOS has no
  ///      back button, so this is the primary exit there. It must not fade out
  ///      after a few seconds: that is exactly how a control becomes invisible;
  ///   3. a double tap anywhere.
  ///
  /// The wrapper is a no-op in the normal state. The double-tap recognizer is
  /// only attached while immersive, so it never sits in the gesture arena above
  /// the grid's own taps when there is nothing to exit from.
  Widget _wrapExits(Widget child) {
    if (!_immersive) return child;
    return PopScope(
      // Route 1. `canPop: false` so the pop is intercepted rather than taking
      // the whole shell off the navigator — there is nothing under it.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveImmersive();
      },
      child: GestureDetector(
        // Route 3. Translucent so the grid underneath still receives taps.
        behavior: HitTestBehavior.translucent,
        onDoubleTap: _leaveImmersive,
        child: child,
      ),
    );
  }

  void _syncDashboardVisible() {
    final home = _tab == _Tab.home;
    context.read<GpsSpeedController>().setDashboardVisible(home);
    // 🔴 BOTH controllers, from the ONE place the tab is written. Design 0046's
    // review found a `_tab` assignment that bypassed this sync and no test
    // noticed, because every test drove the setter rather than the shell —
    // adding a second gated stream doubles the cost of that mistake, so it is
    // wired here rather than beside each caller.
    context.read<GForceController>().setDashboardVisible(home);
  }

  Future<void> _maybeShowDisclaimer() async {
    if (await kDisclaimerAck.acknowledged()) return;
    if (!mounted) return;
    await showCommunityDisclaimer(context);
    await kDisclaimerAck.markAcknowledged();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // 🔴 Read ONCE and handed to whichever bar is built — the bottom bar in
    // portrait, the rail in landscape (design 0105 P2). Both map index ⇄ tab
    // through this one list; a second, slightly different list is the
    // advanced-mode-only wrong-tab bug design 0063 §3.4 warns about.
    final tabs = _visibleTabs;
    // design 0105 P2: the layout follows the window's SHAPE (see
    // `wide_layout.dart`). Full screen hides the rail exactly as it hides the
    // bottom bar — design 0062 is about our chrome, whichever side it is on.
    final window = MediaQuery.sizeOf(context);
    if (!_immersive && WideLayout.useRail(window)) {
      return _buildRailScaffold(
        context,
        l10n,
        tabs,
        compact: WideLayout.compactRail(window),
      );
    }
    return Scaffold(
      appBar: _immersive
          ? null
          : _BrandAppBar(
              onOpenConnection: _openConnectionTarget,
              // Only on 主頁, and only there (design 0062 §7.1-5): full screen
              // only means anything on the grid. The home-editor action that
              // used to sit beside it under the same rule is gone from this bar
              // — see [_BrandAppBar.onEnterFullscreen]. `_openHomeEditor` is
              // still wired, just from the grid's own row instead.
              onEnterFullscreen: _enterFullscreenAction,
            ),
      // 🔴 `top` / `bottom` FOLLOW `_immersive`, and that is the whole point of
      // this pair (design 0062 §3.2).
      //
      // In the normal state the AppBar already insets the top (status bar /
      // notch / Dynamic Island) and the NavigationBar insets the bottom (home
      // indicator), so guarding them here too would double-pad — hence `false`.
      // Take those two away and the premise is gone: the grid would run under
      // the notch and under the home indicator.
      //
      // ⚠️ That bug is INVISIBLE on Android, where both insets are 0. It only
      // shows on a notched iPhone, which is why `fullscreen_mode_test.dart` F3
      // asserts these two flags directly rather than trusting a screenshot.
      body: SafeArea(
        top: _immersive,
        bottom: _immersive,
        child: _buildContent(),
      ),
      bottomNavigationBar: _immersive
          ? null
          : NavigationBarTheme(
              data: NavigationBarThemeData(
                backgroundColor: context.colors.panel,
                indicatorColor: context.accent.accent.withValues(alpha: 0.16),
                labelTextStyle: WidgetStateProperty.resolveWith(
                  (states) => TextStyle(
                    fontSize: 10,
                    letterSpacing: 1,
                    fontWeight: FontWeight.w600,
                    color: states.contains(WidgetState.selected)
                        ? context.accent.accent
                        : context.colors.muted,
                  ),
                ),
                iconTheme: WidgetStateProperty.resolveWith(
                  (states) => IconThemeData(
                    color: states.contains(WidgetState.selected)
                        ? context.accent.accent
                        : context.colors.muted,
                  ),
                ),
              ),
              // 🔴 All three of these read `_visibleTabs` and NOTHING computes
              // the visible set a second time (design 0063 §3.4). The menu
              // position and `_Tab.index` are different numbers now, and the
              // way this goes wrong is silent: a bar built from a second,
              // slightly different list would put the user on History when they
              // tapped Settings, in advanced mode only — so every existing test
              // (all personal-mode) would stay green.
              child: NavigationBar(
                selectedIndex: tabs.indexOf(_tab),
                onDestinationSelected: (i) => _setTab(tabs[i]),
                destinations: [
                  for (final t in tabs)
                    NavigationDestination(
                      icon: Icon(_navIcon(t)),
                      selectedIcon: Icon(_navSelectedIcon(t)),
                      label: _navLabel(l10n, t),
                    ),
                ],
              ),
            ),
    );
  }

  /// Enter full screen — offered on 主頁 only (design 0062 §7.1-5), from the
  /// brand bar or, on a phone on its side, from the rail (design 0105 P2).
  VoidCallback? get _enterFullscreenAction =>
      _tab == _Tab.home ? () => _setImmersive(true) : null;

  /// The four pages plus the full-screen exit button, shared verbatim by the
  /// portrait and the landscape scaffold — only the chrome around it differs.
  Widget _buildContent() {
    // 🔴 The GlobalKey is what keeps every page's state across a rotation
    // (design 0105 P2). Portrait and landscape put this subtree under
    // different parents — the Scaffold body vs. the rail's Row — and without
    // a GlobalKey Flutter would throw the four pages away and build them
    // again: the devices page would re-run its `initState`, every list would
    // jump to the top, and History would reload. With it the subtree is
    // MOVED. It sits on the Stack, INSIDE `_wrapExits`, because entering full
    // screen re-parents it too (under the exits' PopScope / GestureDetector) —
    // which until now rebuilt every page on each entry and exit.
    return _wrapExits(
      Stack(
        key: _contentKey,
        children: [
          IndexedStack(
            index: _tab.index,
            children: [
              // 🔴 The SLOT stays, the CONTENT does not (owner ruling
              // 2026-08-15, amending design 0063 §3.4).
              //
              // §3.4's rule was "the children do not follow `_visibleTabs`",
              // and the two reasons it gave are both about REMOVING a child:
              // every later page's index shifts, and the preserved tab state
              // is thrown away. Neither applies to swapping one child's
              // content — the list is still four long, so `_tab.index` still
              // points where it always did.
              //
              // What this buys is not paint. `IndexedStack` paints only the
              // selected child, so the offstage home grid never repainted.
              // It BUILDS and LAYS OUT, and `_ModuleTile` /
              // `_LiveReading` hold `context.watch<TelemetryController>()`
              // (`home_tiles.dart`), which notifies on every sample — so in
              // advanced mode, with a unit connected, an unreachable page
              // was rebuilding at telemetry rate for as long as the app ran.
              //
              // 🔑 The state loss is real and is the point of the trade: the
              // grid's scroll offset resets when the user comes BACK to
              // personal mode. That is a rare, deliberate action, and the
              // page it resets is one they could not see a moment ago.
              // Losing it on every tab switch — what §3.4 was protecting
              // against — would be a different matter entirely.
              //
              // 🔵 In personal mode the page stays mounted on the other tabs
              // (that is what keeps its scroll offset), so the gate holds the
              // two telemetry controllers' notifications while 主頁 is not the
              // selected tab or a page covers the shell (2026-12-24 review,
              // HOME-03; `home_visibility_gate.dart`).
              if (_mode == AppMode.advanced)
                const SizedBox.shrink()
              else
                HomeVisibilityGate(
                  visible: _tab == _Tab.home,
                  child: HomePage(
                    onOpenDevices: () => _setTab(_Tab.devices),
                    onEdit: _openHomeEditor,
                    onOpenDetail: _openDetailFromHome,
                  ),
                ),
              // The dashboard's stale-telemetry banner links to Settings,
              // and the dashboard now lives inside a route this page pushes
              // — so the callback is threaded down rather than re-derived
              // there. Every tab change in this file goes through `_setTab`,
              // which is the only thing keeping gate condition 3 in step
              // with what is on screen.
              //
              // The SAME callback the shell's own push uses, because the
              // route it has to leave is the same one: this list pushes
              // [DeviceDetailPage] too, and a second copy that only did
              // `_setTab` would put the invisible-tab-switch defect back on
              // one of the two entrances. See [_openSettingsFromDetail].
              // design 0105 P5: the three pages with no width cap of their
              // own are centred at 560 in landscape; in portrait
              // [LandscapeMaxWidth] passes the constraints straight through.
              LandscapeMaxWidth(
                child: DevicesPage(
                  active: _tab == _Tab.devices,
                  onOpenSettings: _openSettingsFromDetail,
                ),
              ),
              // Re-keyed on each switch to 歷史 so it reloads the latest
              // records.
              //
              // 🔴 And MOUNTED only while 歷史 is the selected tab (2026-12-24
              // review) — the home slot's trade above, made for every visit
              // rather than for a mode change. Offstage it kept building and
              // laying out its list of up to [kHistoryRowCap] rows whenever a
              // controller it depends on notified, and `TelemetryController`
              // notifies on every frame. Staying mounted bought nothing: the
              // re-key throws the state away on the way back in anyway, and
              // none of it (range, picked unit, scroll offset) is persisted.
              // An export already under way does not need the screen either —
              // `exportHistoryCsv` captures everything before its first await.
              LandscapeMaxWidth(
                child: _tab == _Tab.history
                    ? HistoryScreen(key: ValueKey(_historyEpoch))
                    : const SizedBox.shrink(),
              ),
              LandscapeMaxWidth(
                child: SettingsScreen(
                  deviceInfoPanelBuilder: widget.deviceInfoPanelBuilder,
                ),
              ),
            ],
          ),
          // Exit route 2 of 3 (design 0062 Q1). Inside the Stack, not the
          // ListView: a button that scrolls away is a button that is not
          // there when the user panics.
          if (_immersive) _FullscreenExitButton(onPressed: _leaveImmersive),
        ],
      ),
    );
  }

  /// The landscape shell (design 0105 P2, mock §2 / §5): a left
  /// [NavigationRail] in place of the bottom bar, and the brand bar to the
  /// RIGHT of it rather than above it.
  ///
  /// [compact] — a phone on its side, where height is what runs out: the top
  /// bar goes away entirely and its connection pill and full-screen button
  /// move into the rail (mock §5 right).
  ///
  /// Insets: the rail takes the left one (a side notch, a car's left system
  /// bar) and the top; the right-hand side takes the rest. Neither pads the
  /// side the other already owns.
  Widget _buildRailScaffold(
    BuildContext context,
    AppLocalizations l10n,
    List<_Tab> tabs, {
    required bool compact,
  }) {
    final accent = context.accent.accent;
    final muted = context.colors.muted;
    final fullscreen = _enterFullscreenAction;
    final rail = NavigationRailTheme(
      data: NavigationRailThemeData(
        backgroundColor: context.colors.panel,
        indicatorColor: accent.withValues(alpha: 0.16),
        selectedIconTheme: IconThemeData(color: accent),
        unselectedIconTheme: IconThemeData(color: muted),
        // The bottom bar's label style, so a rotation changes where the tabs
        // are and nothing about how they read.
        selectedLabelTextStyle: TextStyle(
          fontSize: 10,
          letterSpacing: 1,
          fontWeight: FontWeight.w600,
          color: accent,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontSize: 10,
          letterSpacing: 1,
          fontWeight: FontWeight.w600,
          color: muted,
        ),
      ),
      child: NavigationRail(
        // Labels always: an icon-only rail would be the wordless control this
        // project has been told about four times (FB-70 / 103 / 107 / 108).
        labelType: NavigationRailLabelType.all,
        // Scrolls rather than overflows when a short window and a large font
        // leave too little height. On a phone on its side the pill and the
        // full-screen button are PINNED (top / bottom) and only the tabs
        // scroll between them: measured on an 844×390 emulator, an unpinned
        // full-screen button — 主頁's only way in — ended up below the fold.
        scrollable: true,
        leadingAtTop: compact,
        trailingAtBottom: compact,
        groupAlignment: -1,
        leading: _RailHeader(
          compact: compact,
          onOpenConnection: _openConnectionTarget,
        ),
        trailing: compact && fullscreen != null
            ? _RailFullscreenButton(onPressed: fullscreen)
            : null,
        selectedIndex: tabs.indexOf(_tab),
        onDestinationSelected: (i) => _setTab(tabs[i]),
        destinations: [
          for (final t in tabs)
            NavigationRailDestination(
              icon: Icon(_navIcon(t)),
              selectedIcon: Icon(_navSelectedIcon(t)),
              label: Text(_navLabel(l10n, t)),
            ),
        ],
      ),
    );
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: context.colors.panel,
            child: SafeArea(right: false, child: rail),
          ),
          VerticalDivider(width: 1, thickness: 1, color: context.colors.line),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeLeft: true,
              child: Column(
                children: [
                  if (!compact)
                    _BrandAppBar(
                      onOpenConnection: _openConnectionTarget,
                      onEnterFullscreen: fullscreen,
                      // The mark sits at the top of the rail (mock §2).
                      showBrand: false,
                    ),
                  Expanded(
                    child: SafeArea(
                      // The bar insets the top when it is there; without it
                      // the content does. No bottom bar either way, so the
                      // home indicator is this side's to avoid.
                      top: compact,
                      child: _buildContent(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Exit route 2 of 3 for full-screen mode (design 0062 Q1).
///
/// 🔴 Three properties of this button are requirements, not styling:
///
///   * **it never fades out.** A control that disappears after N seconds is the
///     same failure this project shipped twice already (home editor button,
///     FB-70's rename pencil), except here it is the ONLY exit an iPhone user
///     has — iOS has no back button;
///   * **its tap target is at least 40×40 dp.** FB-70 was a fully working
///     rename feature behind a 14×14 dp hit box, and users deleted and re-added
///     devices instead of finding it. `fullscreen_mode_test.dart` F5 measures
///     this rather than merely asserting the widget exists;
///   * **it carries a tooltip and a semantics label**, so the icon alone does
///     not have to explain itself.
class _FullscreenExitButton extends StatelessWidget {
  const _FullscreenExitButton({required this.onPressed});

  final VoidCallback onPressed;

  /// Minimum tap target. Named so the test can assert against the same number
  /// the widget is built from, instead of a literal copied into both places.
  static const double kMinTapTarget = 40;

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context).fullscreenExit;
    return Positioned(
      top: 8,
      right: 8,
      child: Semantics(
        button: true,
        label: label,
        child: Material(
          // Translucent rather than opaque: it sits on top of the grid, and the
          // card under it should stay readable.
          color: context.colors.panel.withValues(alpha: 0.72),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: Tooltip(
            message: label,
            child: InkWell(
              onTap: onPressed,
              customBorder: const CircleBorder(),
              child: const SizedBox(
                width: kMinTapTarget,
                height: kMinTapTarget,
                child: Icon(Icons.fullscreen_exit, size: 22),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// App bar showing the brand mark + a live connection-state pill (mockup
/// `.appbar` / `.conn`). The pill surfaces the current link state; where a tap
/// on it goes is the shell's decision ([_RootShellState._openConnectionTarget]).
class _BrandAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _BrandAppBar({
    required this.onOpenConnection,
    this.onEnterFullscreen,
    this.showBrand = true,
  });

  /// Draw the mark and the brand name. False only in the landscape shell,
  /// where the mark sits at the top of the rail instead (design 0105 P2, mock
  /// §2) — the bar then carries just the two controls.
  final bool showBrand;

  /// Where the connection pill goes — see [_RootShellState._openConnectionTarget]
  /// for the rule and why design 0046 R2 survives it.
  final VoidCallback onOpenConnection;

  /// Enter full screen (design 0062). Null on every tab but 主頁, and this is
  /// the ONLY way in — design 0062 Q1 rules out a gesture for entering, so an
  /// accidental double tap can never remove the chrome the user is using.
  ///
  /// 🔴 It is also the ONLY action icon left in this bar, and that is deliberate
  /// (owner ruling 2026-08-15, from the field: 「但看不到」). It used to sit to
  /// the left of an equally grey 18 px `Icons.tune`, so the bar offered two
  /// muted glyphs of the same weight and neither read as the one you wanted.
  /// The `tune` twin was the WEAKER of the two to lose: the home editor already
  /// has a labelled entry at the foot of the grid ([HomePage.onEdit] /
  /// `_EditLayoutRow`), added 2026-08-07 for this exact reason, whereas full
  /// screen has no second route in at all. So `tune` is gone from here, and
  /// what remains is bigger (22 px) and drawn in the body text colour rather
  /// than `muted`.
  ///
  /// ⚠️ NOT amber. Amber is what the connection pill turns while CONNECTING,
  /// two icons to the right — a permanently amber glyph beside it would read as
  /// a status light rather than a button.
  final VoidCallback? onEnterFullscreen;

  @override
  Size get preferredSize => const Size.fromHeight(58);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      titleSpacing: 16,
      toolbarHeight: 58,
      title: !showBrand ? null : Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: context.colors.panel,
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              border: Border.all(color: context.accent.accent, width: 1.4),
            ),
            child: Icon(Icons.bolt, size: 18, color: context.accent.accent),
          ),
          const SizedBox(width: 10),
          // 🔵 FB-108 — `Flexible`, and this is a fix in its own right. The
          // brand text was unbounded in a `Row` inside the bar, so on a 320 dp
          // phone at a large text scale the bar OVERFLOWED rather than
          // shortening anything (measured 2026-09-02: 191 px past the right
          // edge in the fixed-advance test font). Adding a word to the action
          // beside it would have made that worse; ellipsising the brand name
          // is the one thing in this bar that can be lost without losing
          // information the user needs.
          Flexible(
            child: Text(
              // Owner ruling 2026-12-24 (review Q7): the edition's own mark.
              AppConfigScope.of(context).wordmark,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: context.colors.text,
              ),
            ),
          ),
        ],
      ),
      actions: [
        // 🔵 **FB-108 (2026-09-02) — the glyph travels with the word**, the
        // same correction the history chart's own full-screen entry took in
        // the same batch (`history_screen.dart`).
        //
        // 🔴 This button has been reported once already: 2026-08-15, from the
        // field, verbatim 「但看不到」 — and the answer then was to make it
        // bigger (22 px) and drop `muted` for the body colour, while leaving it
        // wordless. It is still the only way in (design 0062 Q1 rules out a
        // gesture), and this project has now been told four times that a
        // wordless entry is one nobody finds (FB-70 / FB-103 / FB-107 / FB-108).
        if (onEnterFullscreen != null)
          Semantics(
            button: true,
            label: AppLocalizations.of(context).fullscreenEnter,
            child: InkWell(
              onTap: onEnterFullscreen,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                // 40 px floor on both axes (FB-70) — the height is this
                // padding plus the 22 px glyph.
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Word first, glyph second — the bar reads left-to-right
                    // into this control, so a leading glyph would put the
                    // unlabelled thing back in the reported position.
                    Text(
                      AppLocalizations.of(context).fullscreenEnter,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.colors.text,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(Icons.fullscreen,
                        size: 22, color: context.colors.text),
                  ],
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 14),
          child: Center(child: _ConnectionPill(onTap: onOpenConnection)),
        ),
      ],
    );
  }
}

/// [_ConnectionPill.presentationOf], reachable from tests.
@visibleForTesting
(bool, Color, String) connectionPillPresentation(ConnectionController conn) =>
    _ConnectionPill.presentationOf(conn);

/// Compact connection indicator (mockup `.conn` pill). Green when a link is
/// ready (the primary, or a secondary with no primary — 2026.11.19/004), amber
/// while connecting, danger-red otherwise.
class _ConnectionPill extends StatelessWidget {
  const _ConnectionPill({required this.onTap});

  final VoidCallback onTap;

  /// The link state as the pill draws it: (demo, colour, label). Shared with
  /// the rail's compact pill (design 0105 P2), so a rotation cannot change
  /// what the status SAYS.
  static (bool, Color, String) presentationOf(ConnectionController conn) {
    // 🔴 Four link states, four fixed status colours — never the accent. Pick
    // green as your theme and `CONNECTING` would be `CONNECTED`; the pill is
    // the app's most-read status and the two labels differ by one word.
    // `accent_classification_test.dart` drives exactly this case.
    //
    // design 0097 review: a demo link is never `CONNECTED` — that word under a
    // banner saying no device is connected contradicts itself, and it was in
    // every store screenshot. Amber, the banner's colour.
    final demo = isDemoDeviceId(conn.connectedDeviceId);
    final (Color color, String label) = switch (conn.linkState) {
      BleLinkState.ready when demo => (AppSemantics.warn, 'DEMO'),
      BleLinkState.ready => (AppSemantics.good, 'CONNECTED'),
      BleLinkState.connecting ||
      BleLinkState.connected => (AppSemantics.warn, 'CONNECTING'),
      BleLinkState.disconnecting => (AppSemantics.warn, 'CLOSING'),
      // 2026.11.19/004: no primary link, but secondaries streaming (design
      // 0103 allows it) — connected, not OFFLINE.
      BleLinkState.disconnected when conn.isAnyOnline =>
        (AppSemantics.good, 'CONNECTED'),
      BleLinkState.disconnected => (AppSemantics.danger, 'OFFLINE'),
    };
    return (demo, color, label);
  }

  @override
  Widget build(BuildContext context) {
    final conn = context.watch<ConnectionController>();
    final (demo, color, label) = presentationOf(conn);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: context.colors.panel,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(color: context.colors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(demo ? Icons.science_outlined : Icons.bluetooth,
                size: 13, color: color),
            const SizedBox(width: 6),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.5,
                color: context.colors.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The top of the landscape rail (design 0105 P2): the brand mark — or, on a
/// phone on its side, where the top bar is gone, the connection status in its
/// place (mock §5 right). The pill taps through to where the bar's pill goes.
///
/// ⚠️ The compact rail carries NO mark, a deliberate departure from mock §5:
/// measured on a 844×390 dp emulator (2026-11-13) the mark, the pill, four
/// labelled tabs and the full-screen button did not fit 390 dp less the
/// status bar, and the button — 主頁's only way into full screen — ended up
/// below the fold. The mark is the one item that says nothing.
class _RailHeader extends StatelessWidget {
  const _RailHeader({required this.compact, required this.onOpenConnection});

  final bool compact;
  final VoidCallback onOpenConnection;

  @override
  Widget build(BuildContext context) {
    final mark = Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: context.colors.panel,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: context.accent.accent, width: 1.4),
      ),
      child: Icon(Icons.bolt, size: 18, color: context.accent.accent),
    );
    if (!compact) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        child: mark,
      );
    }
    final conn = context.watch<ConnectionController>();
    final (demo, color, label) = _ConnectionPill.presentationOf(conn);
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: const ValueKey('rail-connection-pill'),
            onTap: onOpenConnection,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            child: Container(
              width: 68,
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              decoration: BoxDecoration(
                color: context.colors.panel,
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                border: Border.all(color: context.colors.line),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(demo ? Icons.science_outlined : Icons.bluetooth,
                          size: 13, color: color),
                      const SizedBox(width: 4),
                      Container(
                        width: 6,
                        height: 6,
                        decoration:
                            BoxDecoration(color: color, shape: BoxShape.circle),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  // Scaled down rather than wrapped or clipped: the rail is
                  // 80 dp wide whatever the font, and the word is the status.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 9,
                        letterSpacing: 0.5,
                        color: context.colors.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full screen's way in on a phone on its side, where the bar that normally
/// carries it is gone (design 0105 P2). The bar's rules travel with it: the
/// word with the glyph (FB-108), a 40 dp floor (FB-70), body colour not amber.
class _RailFullscreenButton extends StatelessWidget {
  const _RailFullscreenButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context).fullscreenEnter;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          key: const ValueKey('rail-fullscreen'),
          onTap: onPressed,
          borderRadius: BorderRadius.circular(6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fullscreen, size: 22, color: context.colors.text),
                  const SizedBox(height: 2),
                  SizedBox(
                    width: 68,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: context.colors.text,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Community disclaimer (mockup startup `.modal` / `.sheet`).
// ---------------------------------------------------------------------------

/// Whether the user has acknowledged the startup disclaimer.
///
/// The body of this used to live here as a private `Disclaimer` class. Design
/// 0053 needed a second flag of exactly the same shape (the home-editor
/// tutorial), so the mechanism moved to [AckMarker] — a marker file in the
/// app-support dir, versioned so a material change to the text can re-prompt.
/// `data/ack_marker.dart` carries the reasoning for the file, including the
/// settings-table trap it avoids.
const AckMarker kDisclaimerAck = AckMarker('disclaimer_ack_v1');

/// Shows the one-time community disclaimer: non-official / non-commercial
/// notice, GitHub link, and the do-not-re-lock safety warning. Reusable from
/// Settings → 版權與免責聲明 (`重看開場聲明`).
Future<void> showCommunityDisclaimer(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0xD904060A),
    builder: (_) => const _DisclaimerDialog(),
  );
}

class _DisclaimerDialog extends StatelessWidget {
  const _DisclaimerDialog();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Owner ruling 2026-12-24 (review Q7): the mark and the edition line are
    // the build's own. Both were literals, so a pro build introduced itself
    // as the community edition on its very first screen.
    final config = AppConfigScope.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: context.colors.panel2,
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  border: Border.all(color: context.accent.accent, width: 1.4),
                ),
                child: Icon(Icons.bolt, size: 30, color: context.accent.accent),
              ),
              const SizedBox(height: 14),
              Text(
                config.wordmark,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                  color: context.colors.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                switch (config.edition) {
                  AppEdition.community => l10n.disclaimerCommunityEdition,
                  AppEdition.pro => l10n.disclaimerProEdition,
                },
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 3,
                  color: context.accent.accent,
                ),
              ),
              const SizedBox(height: 16),
              const _DisclaimerBody(),
              const SizedBox(height: 12),
              const _DoNotRelockWarning(),
              const SizedBox(height: 12),
              _GitHubButton(),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      l10n.disclaimerAcknowledgeButton,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DisclaimerBody extends StatelessWidget {
  const _DisclaimerBody();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final muted = TextStyle(
      fontSize: 12,
      height: 1.7,
      color: context.colors.muted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.disclaimerBodyPara1, style: muted),
        const SizedBox(height: 9),
        Text(l10n.disclaimerBodyPara2, style: muted),
      ],
    );
  }
}

/// The "do not re-lock" safety warning (mockup `.warnbox`).
class _DoNotRelockWarning extends StatelessWidget {
  const _DoNotRelockWarning();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppSemantics.warn.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: AppSemantics.warn.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 15,
            color: AppSemantics.warn,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              AppLocalizations.of(context).disclaimerDoNotRelock,
              style: const TextStyle(
                fontSize: 11,
                height: 1.5,
                color: AppSemantics.warn,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// GitHub link row (mockup `.ghbtn`). Opens the project URL in the external
/// browser; falls back to copying the link if no browser can handle it.
class _GitHubButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () async {
          final l10n = AppLocalizations.of(context);
          final messenger = ScaffoldMessenger.of(context);
          final projectUrl = AppConfigScope.of(context).projectUrl;
          final uri = Uri.parse(projectUrl);
          var opened = false;
          try {
            opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
          } catch (_) {
            opened = false;
          }
          if (!opened) {
            await Clipboard.setData(ClipboardData(text: projectUrl));
            messenger.showSnackBar(
              SnackBar(
                duration: const Duration(milliseconds: 1600),
                content: Text(l10n.commonOpenBrowserFailed(projectUrl)),
              ),
            );
          }
        },
        icon: const Icon(Icons.open_in_new, size: 16),
        label: Text(
          AppLocalizations.of(context).disclaimerViewGithub,
          style: const TextStyle(fontSize: 12.5),
        ),
      ),
    );
  }
}
