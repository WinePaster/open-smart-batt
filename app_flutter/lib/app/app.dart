// The app widget: providers, theme, language, and what happens when the app
// goes to the background and comes back. Moved out of main.dart unchanged
// (design 0118 M4); main.dart exports it.

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../ble/ble.dart';
import '../config/app_config.dart';
import '../config/control_features.dart';
import '../data/data.dart';
import '../models/models.dart';
import '../state/state.dart';
import '../theme/app_theme.dart';
import '../ui/demo/demo_ui.dart';
import '../ui/util/orientation_policy.dart';
import '../ui/shell/root_shell.dart';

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
    // The observer hears changes only, and iOS can start the app in the
    // background to hand a link back (design 0060). Say where it started.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      widget.services.connection
          .noteLaunchLifecycle(WidgetsBinding.instance.lifecycleState?.name);
    }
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
