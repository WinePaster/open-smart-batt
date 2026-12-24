// The app's main shell: which tabs there are, the bar or rail that switches
// them and the page behind each one. Moved out of main.dart unchanged
// (design 0118 M3); main.dart exports it.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../ble/ble.dart';
import '../../config/app_config.dart';
import '../../demo/demo.dart';
import '../../models/models.dart';
import '../../state/state.dart';
import '../../theme/app_theme.dart';
import '../alerts/alert_settings_page.dart';
import '../devices/device_detail_page.dart';
import '../devices/devices_page.dart';
import '../history/history_screen.dart';
import '../home/home_editor_page.dart';
import '../home/home_page.dart';
import '../home/home_visibility_gate.dart';
import '../home/power_bank_exclusive_dialog.dart';
import '../settings/settings_screen.dart';
import '../util/update_check.dart';
import '../util/wide_layout.dart';
import '../vehicles/vehicle_ui.dart';
import '../widgets/landscape_max_width.dart';
import '../disclaimer/community_disclaimer.dart';

part 'shell_chrome.dart';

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
                        ? context.textColors.accent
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
          color: context.textColors.accent,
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
