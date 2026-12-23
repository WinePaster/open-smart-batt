/// OpenSmartBatt — Settings screen (mockup screen 5).
///
/// Five cards: 連線 (connection), 顯示 (display), 資料 (data), 診斷/開發者
/// (diagnostics — raw BLE packet log DEFAULT OFF + export `.log`), and 關於
/// (about: version / GitHub / PROTOCOL.md / copyright). All settings bind to
/// [SettingsController]; data/log actions go through [TelemetryController].
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../alerts/alert_consent_dialog.dart';
import '../dashboard/capture_mark_labels.dart';
import '../diagnostics/capture_wizard.dart';
import '../../config/app_config.dart';
import '../../demo/demo.dart';
import '../../models/models.dart';
import '../../state/state.dart';
import '../../theme/app_theme.dart';
import '../util/export_scope.dart';
import '../util/export_share.dart';
import '../util/export_writers.dart';
import '../util/update_check.dart';
import '../vehicles/vehicle_ui.dart';
import '../vehicles/vehicles_page.dart';
import '../widgets/industrial.dart';
import '../../ble/ble.dart' show BleService;
import 'conn_priority.dart';
import 'g_calibration_wizard.dart';
import 'measurement_explainer.dart';
import 'partners_page.dart';
import 'report_problem.dart';
import 'g_meter_consent_dialog.dart';
import 'speed_consent_dialog.dart';
import 'thanks_list.dart';


/// Community project links (mockup startup disclaimer + About card).
const String kGithubUrl = 'https://github.com/WinePaster/open-smart-batt';
const String kProtocolUrl =
    'https://github.com/WinePaster/open-smart-batt/blob/main/docs/PROTOCOL.md';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.deviceInfoPanelBuilder});

  // 🔴 `onOpenDevices` is GONE (design 0051). It existed for exactly one row —
  // the design 0046 R20 signpost to the watchface picker — and that row went
  // with the picker. A callback threaded from the shell to nothing is how a
  // screen quietly grows a second navigation path later, so it is removed
  // rather than left available.

  /// Optional device-info panel supplied by a closed-source build. NULL on the
  /// open build, where nothing is rendered and the screen is byte-identical to
  /// before the slot existed.
  ///
  /// The open side knows only WHERE the panel goes, never what it contains: a
  /// closed composition root passes `bootstrap(deviceInfoPanelBuilder: …)` and
  /// reads its own [DeviceMetadata] inside the builder. No closed selector,
  /// label or field name is referenced here.
  final WidgetBuilder? deviceInfoPanelBuilder;

  @override
  Widget build(BuildContext context) {
    final panel = deviceInfoPanelBuilder;
    return ListView(
      padding: const EdgeInsets.fromLTRB(15, 3, 15, 14),
      children: [
        const _ConnectionCard(),
        if (panel != null) panel(context),
        const _DisplayCard(),
        const _AlertsCard(),
        const _DataCard(),
        const _DiagnosticsCard(),
        const _AboutCard(),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 連線 / Connection
// ---------------------------------------------------------------------------

class _ConnectionCard extends StatelessWidget {
  const _ConnectionCard();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final l10n = AppLocalizations.of(context);
    return IndustrialCard(
      heading: l10n.settingsConnectionHeading,
      headingIcon: Icons.bluetooth,
      child: Column(
        children: [
          SettingsRow(
            label: l10n.settingsAutoReconnectLabel,
            sub: l10n.settingsAutoReconnectSub,
            info: l10n.settingsAutoReconnectInfo,
            trailing: _Toggle(
              value: s.autoReconnect,
              onChanged: s.setAutoReconnect,
            ),
          ),
          // design 0103: the multi-device switch — here, directly under
          // 自動連線, since design 0114 Q5 (it used to sit under 診斷 / 開發者
          // from its experiment days; 自動連線's ⓘ now points at it).
          // Every build carries it since
          // 0103 stage 6 (2026-11-13); `multiLink` is null only in a build made
          // with --dart-define=OSB_MULTILINK=false. A new install starts with
          // it on, an upgrade keeps the user's choice (design 0113).
          //
          // Listens to the controller itself rather than looking it up as a
          // provider: a surface mounted without the provider (a test harness, a
          // future route outside the shell) must not throw in a flag-on build.
          if (context.watch<ConnectionController>().multiLink case final ml?)
            Builder(builder: (context) {
              // design 0107: simple mode withholds multi-link the way it
              // withholds speed detection (design 0063 Q9) — the row shows the
              // STORED switch, cannot be flipped, and says why.
              final simple = context.select<SettingsController, bool>(
                  (s) => s.mode == AppMode.advanced);
              return SettingsRow(
                label: l10n.multiLinkSettingLabel,
                sub: simple
                    ? l10n.settingsDisabledByAdvancedMode
                    : l10n.multiLinkSettingSub,
                info: simple ? null : l10n.multiLinkSettingInfo,
                trailing: ListenableBuilder(
                  listenable: ml,
                  builder: (_, _) => _Toggle(
                      value: ml.enabled,
                      onChanged: simple ? null : ml.setEnabled),
                ),
              );
            }),
          // design 0106 Phase 4 (mock ⑨): the vehicle list, directly under the
          // switch it depends on — and only while that switch is on, so a user
          // who never turned the experiment on sees no new row (mock ⑧).
          if (context.watch<ConnectionController>().multiLink case final ml?)
            ListenableBuilder(
              listenable: ml,
              // design 0107: hidden while simple mode holds vehicles off.
              builder: (context, _) => !ml.active
                  ? const SizedBox.shrink()
                  // Mock ⑨: a plain settings row (it belongs to the switch
                  // above it, not to the cyan tool links below), whose caption
                  // turns into 「A 車、B 車 · 2 台」 once a car exists.
                  : InkWell(
                      key: const ValueKey('settings-vehicles'),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => const VehiclesPage()),
                      ),
                      child: Builder(builder: (context) {
                        final cars =
                            context.watch<VehicleController?>()?.cars ??
                                const <Vehicle>[];
                        return SettingsRow(
                          label: l10n.vehicleSettingsLabel,
                          sub: cars.isEmpty
                              ? l10n.vehicleSettingsSub
                              : l10n.vehicleSettingsSummary(
                                  [
                                    for (final v in cars)
                                      vehicleDisplayName(l10n, v),
                                  ].join('、'),
                                  cars.length),
                          trailing: Icon(Icons.chevron_right,
                              size: 16, color: context.colors.muted),
                        );
                      }),
                    ),
            ),
          // Background execution and keeping the screen on are two different
          // things. They shared one setting while the wakelock was the only
          // mitigation available; now they are separate.
          // Platform-split copy, ONE live switch (design 0047 Phase 1 — the
          // iOS disable that FB-26 put here is gone, because the thing the
          // switch controls now exists there: bluetooth-central background
          // mode + notify-driven keep-alive). The value/setter dispatch to the
          // platform's own field inside SettingsController; iOS defaults OFF
          // (0047 Q4) and its copy promises only "recorded while the link can
          // be maintained" — iOS scheduling and Low Power Mode still own the
          // schedule, and suspended-and-disconnected minutes leave no rows.
          SettingsRow(
            label: l10n.settingsBackgroundMonitorLabel,
            sub: Platform.isIOS
                ? l10n.settingsBackgroundMonitorSubIos
                : l10n.settingsBackgroundMonitorSubAndroid,
            info: Platform.isIOS
                ? l10n.settingsBackgroundMonitorInfoIos
                : l10n.settingsBackgroundMonitorInfoAndroid,
            trailing: _Toggle(
              value: s.backgroundMonitoring,
              onChanged: s.setBackgroundMonitoring,
            ),
          ),
          SettingsRow(
            label: l10n.settingsKeepAwakeLabel,
            sub: l10n.settingsKeepAwakeSub,
            trailing: _Toggle(
              value: s.keepScreenAwake,
              onChanged: s.setKeepScreenAwake,
            ),
          ),
          const _ScanRssiRow(),
        ],
      ),
    );
  }
}

/// 「搜尋訊號門檻」(何先生 request 2026-11-15; owner ruling: scan list only,
/// default no limit). A stepper rather than a segmented control: seven
/// choices do not fit one row on a phone, and the order (不限制 → weakest →
/// strongest) is itself the meaning — minus relaxes, plus tightens.
class _ScanRssiRow extends StatelessWidget {
  const _ScanRssiRow();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final l10n = AppLocalizations.of(context);
    // Index 0 is 不限制 (null); then the stored choices, weakest first.
    final steps = <int?>[null, ...AppSettings.scanRssiMinOptions];
    final i = steps.indexOf(s.scanRssiMin);
    final at = i < 0 ? 0 : i;
    final v = steps[at];
    return KeyedSubtree(
      key: const ValueKey('settings-scan-rssi'),
      child: _StepperRow(
        label: l10n.settingsScanRssiLabel,
        sub: l10n.settingsScanRssiSub,
        info: l10n.settingsScanRssiInfo,
        value: v == null ? l10n.settingsScanRssiOff : l10n.settingsScanRssiValue('$v'),
        last: true,
        onDown: at > 0 ? () => s.setScanRssiMin(steps[at - 1]) : null,
        onUp: at < steps.length - 1 ? () => s.setScanRssiMin(steps[at + 1]) : null,
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 顯示 / Display
// ---------------------------------------------------------------------------

class _DisplayCard extends StatelessWidget {
  const _DisplayCard();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final l10n = AppLocalizations.of(context);
    return IndustrialCard(
      heading: l10n.settingsDisplayHeading,
      headingIcon: Icons.speed,
      child: Column(
        children: [
          // 🔑 FIRST in the card, ahead of the theme row (design 0063 §3.0.4).
          // Not cosmetic ordering: this control decides whether two rows BELOW
          // it can be touched at all, and a switch that greys out because of
          // something further down the page reads as a fault rather than as a
          // consequence.
          //
          // It also has to be somewhere in 設定 specifically, because 設定 is
          // the only tab present in BOTH modes — it is the way back for a user
          // who turned advanced mode on and lost the grid (0063 P6).
          SettingsRow(
            label: l10n.settingsAppModeLabel,
            sub: l10n.settingsAppModeSub,
            trailing: SegmentedControl<AppMode>(
              selected: s.mode,
              onChanged: s.setMode,
              options: [
                (value: AppMode.personal, label: l10n.settingsAppModePersonal),
                (value: AppMode.advanced, label: l10n.settingsAppModeAdvanced),
              ],
            ),
          ),
          SettingsRow(
            label: l10n.settingsThemeLabel,
            sub: l10n.settingsThemeSub,
            trailing: SegmentedControl<AppThemeMode>(
              selected: s.themeMode,
              onChanged: s.setThemeMode,
              options: [
                (value: AppThemeMode.light, label: l10n.settingsThemeLight),
                (value: AppThemeMode.dark, label: l10n.settingsThemeDark),
                (value: AppThemeMode.auto, label: l10n.settingsThemeAuto),
              ],
            ),
          ),
          const _AccentThemeRow(),
          // Two levels on top of the OS font setting (owner ruling
          // 2026-11-13). Large first: it is the default and today's rendering.
          SettingsRow(
            key: const ValueKey('settings-text-size'),
            label: l10n.settingsTextSizeLabel,
            sub: l10n.settingsTextSizeSub,
            trailing: SegmentedControl<AppTextSize>(
              selected: s.textSize,
              onChanged: s.setTextSize,
              options: [
                (value: AppTextSize.large, label: l10n.settingsTextSizeLarge),
                (value: AppTextSize.small, label: l10n.settingsTextSizeSmall),
              ],
            ),
          ),
          // design 0105 Q2 = B: off by default, so a phone stays portrait
          // unless its user asks. Beside the text size because both decide
          // how the app is drawn, and a head-unit user looking for "make it
          // fit my screen" looks here.
          SettingsRow(
            key: const ValueKey('settings-allow-landscape'),
            label: l10n.settingsAllowLandscapeLabel,
            sub: l10n.settingsAllowLandscapeSub,
            info: l10n.settingsAllowLandscapeInfo,
            trailing: _Toggle(
              value: s.allowLandscape,
              onChanged: s.setAllowLandscape,
            ),
          ),
          SettingsRow(
            label: l10n.settingsLanguageLabel,
            sub: l10n.settingsLanguageSub,
            trailing: SegmentedControl<AppLang>(
              selected: s.lang,
              onChanged: (v) => context.read<SettingsController>().setLang(v),
              options: [
                (value: AppLang.zhHant, label: l10n.settingsLanguageZhHant),
                (value: AppLang.en, label: l10n.settingsLanguageEnglish),
                (value: AppLang.system, label: l10n.settingsLanguageSystem),
              ],
            ),
          ),
          SettingsRow(
            label: l10n.settingsTempUnitLabel,
            trailing: SegmentedControl<TempUnit>(
              selected: s.tempUnit,
              onChanged: s.setTempUnit,
              options: const [
                (value: TempUnit.celsius, label: '°C'),
                (value: TempUnit.fahrenheit, label: '°F'),
              ],
            ),
          ),
          const _SpeedDetectionRow(),
          // 🔴 The EFFECTIVE value, not the stored switch — and that is the
          // opposite of the rule the two switch rows themselves follow
          // (design 0063 Q9: a switch must keep showing what the USER said,
          // even while advanced mode withholds the feature).
          //
          // The difference is what the row IS. `_SpeedDetectionRow` is the
          // user's own answer, so it stays and greys out. This row is a
          // SETTING FOR a feature that is not running: "km/h or mph" for a
          // readout nothing can produce. Greying it out would be a third
          // disabled control in a row, and leaving it live would offer a choice
          // with no observable effect. Owner ruling 2026-08-15, 逐字「整組收起來」.
          if (s.settings.speedDetectionEffective)
            SettingsRow(
              label: l10n.settingsSpeedUnitLabel,
              trailing: SegmentedControl<SpeedUnit>(
                selected: s.speedUnit,
                onChanged: s.setSpeedUnit,
                options: const [
                  (value: SpeedUnit.kmh, label: 'km/h'),
                  (value: SpeedUnit.mph, label: 'mph'),
                ],
              ),
            ),
          // design 0042 §3.9b. Always shown, switch or no switch: the question
          // it answers ("why does it say 0 / why is it stuck?") is asked by
          // people already using the feature, and the consent dialog they saw
          // when they turned it on is not reachable again.
          SettingsLinkRow(
            icon: Icons.help_outline,
            label: l10n.settingsSpeedExplainerLabel,
            onTap: () => showSpeedMeasurementExplainer(context),
          ),
          const _GMeterRow(),
          // Effective, same rule and same reason as the speed-unit row above.
          // ⚠️ Note what this does NOT touch: the stored calibration itself.
          // Design 0045 already ruled that turning the G meter off leaves
          // `gCalibration` alone — "the mount has not moved because the user
          // switched a feature off" — and hiding the row that RE-RUNS the
          // wizard is the same promise one level up. Switch back to personal
          // mode and the calibration is still there.
          if (s.settings.gMeterEffective) const _GCalibrationRow(),
          // design 0045 §3.6b — same shape, same reason.
          SettingsLinkRow(
            icon: Icons.help_outline,
            label: l10n.settingsGForceExplainerLabel,
            onTap: () => showGForceMeasurementExplainer(context),
          ),
          // 🔴 The 錶盤 signpost row is gone (design 0051, 2026-08-09). Design
          // 0046 R20 kept it because "設定 → 錶盤" had shipped and a user who
          // learned that path had to find out where it went. There is now
          // nowhere for it to point: the picker itself is gone, and a row that
          // said "the watchface moved" and then "there is no watchface" in two
          // releases would be worse than the silence.
        ],
      ),
    );
  }
}

/// The GPS speed master switch (design 0042 §3.9).
///
/// Stateful only to hold [_busy]: the consent dialog and the OS permission
/// prompt are two awaits, and a second tap on the switch while either is up
/// would start a parallel flow whose two answers race to write the setting.
///
/// ⚠️ The switch reflects the STORED value at all times, never an optimistic
/// one. A switch that flips first and reverts on cancel makes cancelling look
/// like a failure; this one simply does not move until consent is given.
class _SpeedDetectionRow extends StatefulWidget {
  const _SpeedDetectionRow();

  @override
  State<_SpeedDetectionRow> createState() => _SpeedDetectionRowState();
}

class _SpeedDetectionRowState extends State<_SpeedDetectionRow> {
  bool _busy = false;

  Future<void> _onChanged(bool next) async {
    if (_busy) return;
    final settings = context.read<SettingsController>();
    // Turning it OFF is not a decision anyone has to be walked through, and
    // asking would train the user to dismiss the dialog that matters.
    if (!next) {
      await settings.setSpeedDetection(false);
      return;
    }
    setState(() => _busy = true);
    try {
      final gps = context.read<GpsSpeedController>();
      final agreed = await showSpeedDetectionConsentDialog(context);
      // Cancel is ZERO side effects: nothing written, nothing asked of the OS.
      if (!agreed) return;
      await settings.setSpeedDetection(true);
      // Straight into the OS prompt, while the user is still inside the context
      // they just agreed to (design 0042 §3.5). A refusal leaves the switch ON
      // — consent was given, the OS is what is missing — and the card says so
      // with a route to the settings page.
      await gps.requestPermission();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // 🔴 The STORED switch, never the effective value (design 0063 Q9). While
    // advanced mode withholds the feature the row still shows what the user
    // chose, so switching back is visibly a restoration rather than a fresh
    // decision. The screen answers "what did I say"; the export header answers
    // "what actually happened", and only the second one folds the mode in.
    final on = context.select<SettingsController, bool>(
        (s) => s.settings.speedDetection);
    final blocked = context.select<SettingsController, bool>(
        (s) => s.mode == AppMode.advanced);
    return SettingsRow(
      label: l10n.settingsSpeedDetectionLabel,
      // 🔑 The sub-line CHANGES, it does not merely grey out. A disabled switch
      // with its usual caption underneath is indistinguishable from a broken
      // one — which is the "the feature vanished and nobody knows why" failure
      // this project has warned about in its own design docs — and in a test it
      // looks identical too. Naming the mode is what makes it an answer.
      sub: blocked
          ? l10n.settingsDisabledByAdvancedMode
          : l10n.settingsSpeedDetectionSub,
      subHighlight: blocked || !on,
      trailing: _Toggle(
        value: on,
        onChanged:
            (_busy || blocked) ? null : (v) => unawaited(_onChanged(v)),
      ),
    );
  }
}

/// The G meter master switch (design 0045 §3.5 / Q2).
///
/// Stateful for [_SpeedDetectionRow]'s reason: the consent dialog and the
/// wizard are two awaits, and a second tap while either is up would start a
/// parallel flow. The switch reflects the STORED value at all times.
///
/// 🔴 Consent then wizard, in one gesture. Design 0045 R1 calls "switched on
/// but never calibrated" this feature's biggest risk, because Q8 leaves the
/// dashboard with nothing at all to say about it — so the flow does not offer a
/// natural place to stop halfway. Cancelling the wizard is still allowed (a
/// modal you cannot leave is worse), and the row below then says what is
/// missing, permanently.
class _GMeterRow extends StatefulWidget {
  const _GMeterRow();

  @override
  State<_GMeterRow> createState() => _GMeterRowState();
}

class _GMeterRowState extends State<_GMeterRow> {
  bool _busy = false;

  Future<void> _onChanged(bool next) async {
    if (_busy) return;
    final settings = context.read<SettingsController>();
    if (!next) {
      // Off needs no walking through, and asking would train the user to
      // dismiss the dialog that matters. The stored calibration is left alone
      // — the mount has not moved because a feature was switched off.
      await settings.setGMeterEnabled(false);
      return;
    }
    setState(() => _busy = true);
    try {
      final agreed = await showGMeterConsentDialog(context);
      if (!agreed) return;
      await settings.setGMeterEnabled(true);
      if (!mounted) return;
      // Straight into the wizard, while the user is still inside the context
      // they just agreed to.
      await showGCalibrationWizard(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Stored switch, not effective value — see [_SpeedDetectionRow.build].
    final on = context.select<SettingsController, bool>(
        (s) => s.settings.gMeterEnabled);
    final blocked = context.select<SettingsController, bool>(
        (s) => s.mode == AppMode.advanced);
    return SettingsRow(
      label: l10n.settingsGMeterLabel,
      sub: blocked
          ? l10n.settingsDisabledByAdvancedMode
          : l10n.settingsGMeterSub,
      subHighlight: blocked || !on,
      trailing: _Toggle(
        value: on,
        onChanged:
            (_busy || blocked) ? null : (v) => unawaited(_onChanged(v)),
      ),
    );
  }
}

/// Calibration state, and the two things you can do about it.
///
/// 🔑 This row is where ALL of the feature's guidance lives. Design 0045 Q8
/// ruled that an uncalibrated G meter shows nothing on the dashboard — no card,
/// no placeholder, no hint — so if this row does not say what is missing,
/// nothing does. That is why the sub-line states the CONSEQUENCE ("the card
/// will not appear") rather than only the state.
///
/// Three states, and they are genuinely different:
///
///  * never calibrated — the wizard has not been run;
///  * invalid — it was run, and the still-window check has since decided the
///    mount moved (§3.2). Distinct because "do it again" means something
///    different when you have already done it once;
///  * calibrated — with the date, so "I set this up before I moved the mount"
///    is answerable without guessing.
///
/// "Clear calibration" is separate from the switch on purpose: design 0045
/// §3.5's "校準歸零" is a statement about the MOUNT, and turning a feature off
/// is not one.
class _GCalibrationRow extends StatelessWidget {
  const _GCalibrationRow();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final g = context.watch<GForceController>();
    final at = g.calibratedAt;
    final sub = switch (g) {
      _ when at == null => l10n.settingsGCalibrationNever,
      _ => l10n.settingsGCalibrationDone(_calibratedWhen(at)),
    };
    return Column(
      children: [
        // `SettingsRow` + `InkWell` rather than `SettingsLinkRow`, which has no
        // sub-line — and the sub-line is the entire point of this row.
        InkWell(
          onTap: () => unawaited(showGCalibrationWizard(context)),
          child: SettingsRow(
            label: l10n.settingsGCalibrationLabel,
            sub: sub,
            subHighlight: !g.calibrated,
            trailing:
                Icon(Icons.chevron_right, size: 16, color: context.colors.muted),
          ),
        ),
        if (at != null)
          SettingsLinkRow(
            icon: Icons.restart_alt,
            label: l10n.settingsGCalibrationClear,
            last: true,
            onTap: () async {
              final messenger = ScaffoldMessenger.of(context);
              final done = l10n.settingsGCalibrationCleared;
              await context.read<SettingsController>().setGCalibration(null);
              messenger.showSnackBar(SnackBar(
                duration: const Duration(milliseconds: 1600),
                content: Text(done),
              ));
            },
          ),
      ],
    );
  }
}

/// Local date-time for the calibration row.
///
/// Deliberately NOT the export preamble's ISO-8601: this string is read by the
/// person holding the phone, in their own timezone, and the preamble's rule
/// (never localized, read by whoever receives the file) does not apply to a
/// settings row.
String _calibratedWhen(DateTime at) {
  final l = at.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} '
      '${two(l.hour)}:${two(l.minute)}';
}

// 🔴 The watchface signpost row was DELETED on 2026-08-09 (design 0051).
//
// It was a signpost to the per-device watchface picker, which design 0046 R20
// had moved out of this screen. Both are gone now: there is one dashboard
// layout and nothing to pick. T-new-7 ("Settings is a link, never a second
// writer of `display_layout`") is satisfied vacuously — this file no longer
// mentions the column at all, which is the strongest form of that rule.

// ---------------------------------------------------------------------------
// 警告通知 / Warnings (design 0080 §3.7.2)
// ---------------------------------------------------------------------------

/// The GLOBAL half of design 0080: the master switch, the three tuning
/// parameters, the permission line, and the capability statement.
///
/// 🔴 **The per-DEVICE thresholds are deliberately not here** (§3.7.1). Ruling B
/// made them per unit, so a copy of them on this screen would have to open with
/// a device picker — and the picker is the one thing a unit's own page does not
/// need. What lives here is what is genuinely app-wide: whether to interrupt at
/// all, and how.
///
/// 🔴 **The last card is a RED LINE, not a footnote** (§6.1). This feature
/// watches only while the app is connected; there is no check after the link
/// drops and iOS only has the wake windows `bluetooth-central` gives it. The
/// copy may say "while connected, when a reading passes a limit" and may never
/// say「電池有異常會通知你」, "24-hour monitoring" or anything about iOS
/// background delivery. The precedent is v0.6.15's caveat and the whole of
/// design 0038: what shipped there was an honest failure inside a minute, not a
/// fix, and saying so is what kept the report answerable.
class _AlertsCard extends StatefulWidget {
  const _AlertsCard();

  @override
  State<_AlertsCard> createState() => _AlertsCardState();
}

class _AlertsCardState extends State<_AlertsCard> {
  @override
  void initState() {
    super.initState();
    // 🔴 Only when the feature is ALREADY on. See [AlertPermission.unknown]:
    // iOS reports the same value for "never asked" and "refused", so reading
    // the status for a user who has not been through the first-enable flow
    // would paint a red "refused" row about a prompt they have never seen — and
    // ruling Q4 ships the switch off precisely to protect that one-shot prompt.
    //
    // ⚠️ This is not the only refresh. The 「前往設定」 button sends the user out
    // of the app, and what they do there is invisible from here — so the app
    // root re-reads the status on every resume (`main.dart`). Without that, a
    // user who granted the permission from the system settings would come back
    // to a row still saying they had refused.
    if (context.read<SettingsController>().settings.alertsEnabled) {
      unawaited(context.read<AlertController>().refreshPermission());
    }
  }

  /// The first-enable flow (§3.7.3): explain, then ask, then enable.
  ///
  /// 🔴 **Enabling does NOT depend on the permission being granted**, and that
  /// is design 0008 §3.4's precedent rather than laziness: there, a refused
  /// `POST_NOTIFICATIONS` left the foreground service running and only hid its
  /// notification. What made that a defect was not the service running — it was
  /// that nothing SAID SO. So here the switch goes on, the evaluation and the
  /// on-screen banner work, and the permission row turns red with a way out.
  /// Refusing to enable would trade a silent failure for a dead end.
  Future<void> _enable(BuildContext context) async {
    final settings = context.read<SettingsController>();
    final alerts = context.read<AlertController>();
    if (!await showAlertsConsentDialog(context)) return;
    // Cancelling asks for nothing: the OS never sees a request, so the one iOS
    // prompt is still unspent.
    await alerts.requestPermission();
    await settings.setAlertsEnabled(true);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final alerts = context.watch<AlertController>();
    final l10n = AppLocalizations.of(context);
    return Column(
      children: [
        IndustrialCard(
          heading: l10n.settingsAlertsHeading,
          headingIcon: Icons.notifications_active_outlined,
          child: Column(
            children: [
              SettingsRow(
                label: l10n.settingsAlertsEnableLabel,
                sub: l10n.settingsAlertsEnableSub,
                trailing: _Toggle(
                  value: s.alertsEnabled,
                  // Turning it ON runs the explainer + the permission request
                  // once; turning it OFF is immediate and asks nothing. The
                  // asymmetry is the point of an opt-in.
                  onChanged: (v) => v
                      ? unawaited(_enable(context))
                      : unawaited(s.setAlertsEnabled(false)),
                ),
              ),
              // 🔵 **P3 turned this from a statement of intent into a status**
              // (§7.6.4 hand-over 2, §6.2).
              //
              // ~~a permanent 「將在啟用通知時要求」 with a clock icon~~ — P2
              // could not read the status without spending iOS's one-shot
              // prompt's worth of credibility (see `initState`), so it printed
              // the plan. Now that the request has a home, the row reports what
              // the OS actually says, and a REFUSAL is red with a one-tap route
              // to the system settings.
              //
              // 🔴 It must never fail silently. Design 0008 §3.4 is the logged
              // precedent: a denied permission left the watch running and only
              // hid the notification, so the user's experience was "I turned it
              // on and nothing arrives" — with nothing on any screen to explain
              // it.
              _PermissionRow(
                permission: alerts.permission,
                blocked: alerts.permissionBlocked,
                onOpenSettings: () => unawaited(alerts.openSystemSettings()),
              ),
              _StepperRow(
                label: l10n.settingsAlertsSustainLabel,
                sub: l10n.settingsAlertsSustainSub,
                // Seconds, never sample counts — §3.3.1. A second carries
                // several frames from several selectors, so "5 samples" is a
                // different duration on every product family and is not a unit
                // this row could honestly print.
                value: l10n.settingsAlertsSecondsValue('${s.alertSustainSec}'),
                onDown: s.alertSustainSec > AppSettings.alertSustainMinSec
                    ? () => s.setAlertSustainSec(s.alertSustainSec - 1)
                    : null,
                onUp: s.alertSustainSec < AppSettings.alertSustainMaxSec
                    ? () => s.setAlertSustainSec(s.alertSustainSec + 1)
                    : null,
              ),
              _StepperRow(
                label: l10n.settingsAlertsRepeatLabel,
                sub: l10n.settingsAlertsRepeatSub,
                value: l10n.settingsAlertsMinutesValue('${s.alertRepeatMin}'),
                onDown: s.alertRepeatMin > AppSettings.alertRepeatMinMinutes
                    ? () => s.setAlertRepeatMin(s.alertRepeatMin - 1)
                    : null,
                onUp: s.alertRepeatMin < AppSettings.alertRepeatMaxMinutes
                    ? () => s.setAlertRepeatMin(s.alertRepeatMin + 1)
                    : null,
              ),
              _StepperRow(
                label: l10n.settingsAlertsMaxLabel,
                sub: l10n.settingsAlertsMaxSub,
                last: true,
                value: l10n.settingsAlertsCountValue('${s.alertMaxPerEvent}'),
                onDown: s.alertMaxPerEvent > AppSettings.alertMaxPerEventMin
                    ? () => s.setAlertMaxPerEvent(s.alertMaxPerEvent - 1)
                    : null,
                onUp: s.alertMaxPerEvent < AppSettings.alertMaxPerEventMax
                    ? () => s.setAlertMaxPerEvent(s.alertMaxPerEvent + 1)
                    : null,
              ),
            ],
          ),
        ),
        IndustrialCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.settingsAlertsLimitsTitle,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: context.colors.text,
                ),
              ),
              const SizedBox(height: 6),
              // 🔴 FB-105 — the two per-platform lines that used to sit here
              // are GONE, and the reason is worth keeping.
              //
              // They described the MECHANISM ("the device's data wakes the app
              // for short windows"), which answers no question a user asks on
              // this screen. A real iOS user read "short windows" and concluded
              // detection was intermittent — it is not: alerts are evaluated
              // per frame on BOTH platforms, and design 0047's Phase 2
              // measurement found 65 minutes of background windows with zero
              // gaps. The copy made normal operation sound worse than it is,
              // while burying the one thing that genuinely ends detection
              // (the system reclaiming the app) in a trailing clause.
              //
              // What a user needs is below and on the switch itself
              // ("連線期間偵測到超標時通知"). ⛔ Do not re-add a paragraph here:
              // if the app cannot say WHEN it stopped watching, the fix is to
              // show that state, not to warn in advance that it might happen.
              Text(
                l10n.settingsAlertsLimitsBody,
                style: TextStyle(
                    fontSize: 11.5, height: 1.65, color: context.colors.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// System-notification-permission status (design 0080 §6.2).
///
/// Four states, three of which are the same row with different words — and the
/// fourth is the one this class exists for.
///
/// 🔴 **A refusal is RED and carries a button.** §6.2 names the precedent it is
/// avoiding (design 0008 §3.4): a denied permission that changes nothing on
/// screen produces a user who has turned the feature on, receives nothing, and
/// has no way to find out why. The button is the only route back on iOS, where
/// a refusal cannot be re-asked from inside the app.
///
/// ⚠️ [AlertPermission.unknown] deliberately keeps P2's 「將在啟用通知時要求」
/// wording rather than saying "unknown": before the feature is switched on that
/// IS the truth, and on iOS it is the only honest thing that can be said,
/// because the OS answers "not determined" and "denied" identically.
class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.permission,
    required this.blocked,
    required this.onOpenSettings,
  });

  final AlertPermission permission;

  /// [AlertController.permissionBlocked] — refused AND the feature is on.
  ///
  /// Both halves, because a refusal only MATTERS once something wants to
  /// notify: shouting about it while the master switch is off would be an alarm
  /// about a consequence that does not exist yet.
  final bool blocked;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (sub, colour, icon) = switch (permission) {
      AlertPermission.granted => (
          l10n.settingsAlertsPermissionGranted,
          AppSemantics.good,
          Icons.check_circle_outline,
        ),
      AlertPermission.denied || AlertPermission.permanentlyDenied => blocked
          ? (
              l10n.settingsAlertsPermissionDenied,
              AppSemantics.danger,
              Icons.error_outline,
            )
          : (
              l10n.settingsAlertsPermissionUnknown,
              context.colors.muted,
              Icons.schedule,
            ),
      // Never asked (or a host with no such permission).
      AlertPermission.unknown => (
          l10n.settingsAlertsPermissionPending,
          context.colors.muted,
          Icons.schedule,
        ),
    };
    return Column(
      children: [
        SettingsRow(
          label: l10n.settingsAlertsPermissionLabel,
          sub: sub,
          trailing: blocked
              ? OutlinedButton(
                  onPressed: onOpenSettings,
                  child: Text(l10n.settingsAlertsPermissionOpen),
                )
              : Icon(icon, size: 16, color: colour),
        ),
        // 🔑 Said out loud rather than left implicit: what a refusal costs is
        // the RINGING, not the watching. Without this line a user who reads
        // "refused" has no way to know the banner on the device page still
        // works, and the reasonable conclusion is that the feature is dead.
        if (blocked)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
            child: Text(
              l10n.settingsAlertsPermissionDeniedHelp,
              style: TextStyle(
                  fontSize: 11, height: 1.55, color: context.colors.muted),
            ),
          ),
      ],
    );
  }
}

/// A settings row whose value is nudged by − / +.
///
/// A stepper rather than a slider or a segmented control, and the mockup is only
/// half the reason. The other half is the ranges: 1–60 s, 1–120 min and 1–10
/// have nothing in common but "an integer with a nearest neighbour", so a
/// segmented control would need three different option lists (and would have to
/// forbid the values in between), while a slider on a 1–10 range hands a
/// three-pixel target to a feature FB-70 already showed this project cannot
/// afford to make small.
///
/// A null [onDown] / [onUp] disables that half at the end of the range rather
/// than wrapping around: wrapping turns one stray tap on "1 reminder" into "10".
class _StepperRow extends StatelessWidget {
  const _StepperRow({
    required this.label,
    required this.sub,
    required this.value,
    required this.onDown,
    required this.onUp,
    this.last = false,
    this.info,
  });

  final String label;
  final String sub;

  /// design 0114: passed through to [SettingsRow.info].
  final String? info;
  final String value;
  final VoidCallback? onDown;
  final VoidCallback? onUp;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SettingsRow(
      label: label,
      sub: sub,
      info: info,
      last: last,
      trailing: Container(
        decoration: BoxDecoration(
          color: context.colors.panel2,
          border: Border.all(color: context.colors.line),
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StepButton(
              icon: Icons.remove,
              tooltip: l10n.settingsAlertsStepDown,
              onPressed: onDown,
            ),
            SizedBox(
              width: 58,
              child: Text(
                value,
                textAlign: TextAlign.center,
                style: AppTextStyles.mono(context).copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.colors.text,
                ),
              ),
            ),
            _StepButton(
              icon: Icons.add,
              tooltip: l10n.settingsAlertsStepUp,
              onPressed: onUp,
            ),
          ],
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        tooltip: tooltip,
        color: context.colors.muted,
        // The 40 dp floor again — FB-70. The mockup draws 32x30 and that is a
        // picture, not a hit box.
        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
        padding: EdgeInsets.zero,
      );
}

// ---------------------------------------------------------------------------
// 資料 / Data
// ---------------------------------------------------------------------------

class _DataCard extends StatefulWidget {
  const _DataCard();

  @override
  State<_DataCard> createState() => _DataCardState();
}

class _DataCardState extends State<_DataCard> {
  bool _busy = false;

  /// design 0100: the report row's own spinner. Separate from [_busy] so the
  /// two rows do not show each other's work.
  bool _reporting = false;

  Future<void> _report() async {
    if (_busy || _reporting) return;
    await reportProblem(
      context,
      onBusy: (b) {
        if (mounted) setState(() => _reporting = b);
      },
    );
  }

  /// What history is costing, and how fast — design 0061 T8c.
  ///
  /// 🔴 It is on this screen because the retention control above it stopped
  /// being cheap. Per-minute storage was about 6 MB a year, small enough that
  /// the setting was a preference; per-second storage is roughly 360 MB a year
  /// per unit, and every existing phone keeps `forever` (design 0061 T8a — an
  /// upgrade may not re-decide for anybody). The user therefore has to be able
  /// to SEE the number the setting controls, or the choice they were left with
  /// is one they cannot evaluate.
  ///
  /// Null until counted, and null again if it cannot be counted — the copy
  /// falls back rather than showing a fabricated figure.
  ({String used, String? perYear})? _size;

  @override
  void initState() {
    super.initState();
    unawaited(_measure());
  }

  Future<void> _measure() async {
    // Off the build path: at 60× the row count this is a real query.
    try {
      final stats = await context.read<TelemetryController>().historyStats();
      if (!mounted) return;
      if (stats.count == 0) {
        setState(() => _size = null);
        return;
      }
      final used = formatApproxBytes(stats.count * kApproxCsvRowBytes);
      // Extrapolated from THIS phone's own rate, not from a brochure figure:
      // rows so far over the span they cover. A span under a day is too short
      // to extrapolate honestly, so it says nothing rather than guessing.
      final first = stats.firstAt;
      final spanDays = first == null
          ? 0.0
          : DateTime.now().difference(first).inMinutes / (60 * 24);
      final perYear = spanDays >= 1
          ? formatApproxBytes(
              (stats.count / spanDays * 365).round() * kApproxCsvRowBytes)
          : null;
      setState(() => _size = (used: used, perYear: perYear));
    } catch (_) {
      // ⛔ No number at all rather than a wrong one — the same rule the export
      // sheet's estimate follows (FB-32 applied to a figure).
      if (!mounted) return;
      setState(() => _size = null);
    }
  }

  Future<void> _exportAll() async {
    if (_busy) return;
    // Pick the unit BEFORE showing the spinner — the sheet is the user's
    // decision point, not work.
    // design 0061 T4c: this button HAS a history CSV to describe, so it offers
    // the detail choice. No `since` — "export all data" means all of it, and
    // the size estimate is scoped the same way the file is.
    final target = await chooseExportScope(
      context,
      offerSession: false,
      offerGranularity: true,
    );
    if (target == null || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    // Every phone-side fact the file states, read before the first await
    // (design 0100 moved the writer to `export_writers.dart`, shared with the
    // report bundle). The layout comes from the target — FB-68.
    final capture = ExportCapture.of(context, target);
    // iPad popover anchor (D.7): capture before any await invalidates context.
    final origin = sharePositionFromContext(context);
    try {
      final filename = allDataCsvFileName(target);
      final file = await exportTempFile(filename);
      final rows = await writeAllDataCsv(capture, file);
      // Row count, not text emptiness: the preamble means the file is never
      // empty, so the older `!csv.contains('\n')` test would always pass and
      // hand the user a header-only file with no warning.
      if (rows == 0) {
        await file.delete().catchError((_) => file);
        messenger.showSnackBar(SnackBar(duration: const Duration(milliseconds: 1600), content: Text(l10n.commonNoRecordsToExport)));
        return;
      }
      await shareExportFile(
        file: file,
        filename: filename,
        mimeType: 'text/csv',
        subject: l10n.settingsExportSubjectAllData(capture.appName),
        sharePositionOrigin: origin,
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(duration: const Duration(milliseconds: 1600), content: Text(l10n.commonExportFailed('$e'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    final tele = context.read<TelemetryController>();
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final ok = await _confirm(
      context,
      title: l10n.settingsClearHistoryTitle,
      body: l10n.settingsClearHistoryBody,
      danger: true,
      confirmLabel: l10n.settingsClearConfirm,
    );
    if (!ok) return;
    await tele.clearHistory();
    if (mounted) await _measure();
    messenger.showSnackBar(SnackBar(duration: const Duration(milliseconds: 1600), content: Text(l10n.settingsHistoryCleared)));
  }

  /// Owner ruling 2026-12-24 (review Q9): shortening the window asks first.
  ///
  /// Before this, one tap on the segmented control applied the new period and
  /// deleted every older row on the spot — while 「清除歷史」 right below it
  /// asks. The row's sub-line did say "shortening deletes at once", but the
  /// person who mis-taps is exactly the person who did not read it.
  ///
  /// 🔑 Only when something would actually go: lengthening, or shortening a
  /// history with nothing that old, applies silently as before
  /// ([SettingsController.retentionShrinkImpact] returns null). The dialog
  /// names the cutoff and the exact row count, measured from one [now] that is
  /// then handed to the prune, so what it promised is what gets deleted.
  ///
  /// Cancel writes nothing: the control is drawn from the stored setting, so
  /// it stays on the old segment by itself.
  bool _retentionBusy = false;

  Future<void> _changeRetention(RetentionPolicy next) async {
    if (_retentionBusy) return;
    final settings = context.read<SettingsController>();
    if (next == settings.retention) return;
    _retentionBusy = true;
    try {
      final now = DateTime.now();
      final impact = await settings.retentionShrinkImpact(next, now: now);
      if (!mounted) return;
      if (impact != null) {
        final l10n = AppLocalizations.of(context);
        final ok = await _confirm(
          context,
          title: l10n.settingsRetentionShrinkTitle,
          body: l10n.settingsRetentionShrinkBody(
            _retentionLabel(l10n, next),
            impact.rows,
            DateFormat('yyyy/MM/dd HH:mm').format(impact.cutoff),
          ),
          danger: true,
          confirmLabel: l10n.settingsRetentionShrinkConfirm,
        );
        if (!ok) return;
      }
      await settings.setRetention(next, now: now);
      // The size row describes what the prune just changed.
      if (impact != null && mounted) await _measure();
    } finally {
      _retentionBusy = false;
    }
  }

  static String _retentionLabel(AppLocalizations l10n, RetentionPolicy p) =>
      switch (p) {
        RetentionPolicy.days30 => l10n.retention30Days,
        RetentionPolicy.days90 => l10n.retention90Days,
        RetentionPolicy.days365 => l10n.retention365Days,
        RetentionPolicy.forever => l10n.retentionForever,
      };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final l10n = AppLocalizations.of(context);
    return IndustrialCard(
      heading: l10n.settingsDataHeading,
      headingIcon: Icons.description_outlined,
      child: Column(
        children: [
          // design 0100 Q2: first in the card — the one row a reporter needs.
          SettingsLinkRow(
            key: const ValueKey('settings-report'),
            icon: Icons.outgoing_mail,
            label: l10n.settingsReportLabel,
            sub: l10n.settingsReportSub,
            onTap: _report,
            trailing: _reporting ? const _SmallSpinner() : null,
          ),
          SettingsRow(
            label: l10n.settingsRetentionLabel,
            sub: l10n.settingsRetentionSub,
            info: l10n.settingsRetentionInfo,
            trailing: SegmentedControl<RetentionPolicy>(
              selected: s.retention,
              onChanged: _changeRetention,
              // One label source with the confirmation, which names the
              // period the user just picked.
              options: [
                for (final p in RetentionPolicy.values)
                  (value: p, label: _retentionLabel(l10n, p)),
              ],
            ),
          ),
          // design 0061 T8c. Directly under the control it describes.
          if (_size != null)
            SettingsRow(
              label: l10n.settingsHistorySizeLabel,
              sub: _size!.perYear == null
                  ? l10n.settingsHistorySizeSubShort(_size!.used)
                  : l10n.settingsHistorySizeSub(
                      _size!.used, _size!.perYear!),
              // Nothing to operate — the row is a statement, and the control it
              // describes is the one above it.
              trailing: const SizedBox.shrink(),
            ),
          SettingsLinkRow(
            icon: Icons.file_download_outlined,
            label: l10n.settingsExportAllLabel,
            onTap: _exportAll,
            trailing: _busy ? const _SmallSpinner() : null,
          ),
          SettingsLinkRow(
            icon: Icons.delete_outline,
            label: l10n.settingsClearHistoryLabel,
            onTap: _clear,
            last: true,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 診斷 / Diagnostics
// ---------------------------------------------------------------------------

class _DiagnosticsCard extends StatefulWidget {
  const _DiagnosticsCard();

  @override
  State<_DiagnosticsCard> createState() => _DiagnosticsCardState();
}

class _DiagnosticsCardState extends State<_DiagnosticsCard> {
  bool _busy = false;

  /// Run the guided capture script for the connected unit.
  ///
  /// Requires a live connection: the marks describe states of a device we are
  /// recording, and running it disconnected would write ground truth for
  /// nothing.
  /// 連線節奏: pick a connection priority, remember it (schema v31) and apply
  /// it to every live link now — see [BleService.connectionPriority].
  Future<void> _pickConnectionPriority() async {
    final l10n = AppLocalizations.of(context);
    final conn = context.read<ConnectionController>();
    final settings = context.read<SettingsController>();
    final messenger = ScaffoldMessenger.of(context);
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: ctx.colors.panel,
        title: Text(l10n.settingsConnPriorityTitle,
            style: TextStyle(color: ctx.colors.text, fontSize: 16)),
        children: [
          for (var i = 0; i < connectionPriorityOptions.length; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(i),
              child: Text(
                connectionPriorityLabel(l10n, connectionPriorityOptions[i]),
                style: TextStyle(color: ctx.colors.text),
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final p = connectionPriorityOptions[picked];
    BleService.connectionPriority = BleService.priorityFor(p);
    // Stored like the other settings rows: notify now, write in the background.
    unawaited(settings.setLinkPace(p));
    await conn.applyConnectionPriorityNow();
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 3200),
      content: Text(
          l10n.settingsConnPrioritySet(connectionPriorityLabel(l10n, p))),
    ));
  }

  Future<void> _runCaptureWizard() async {
    final l10n = AppLocalizations.of(context);
    final conn = context.read<ConnectionController>();
    final messenger = ScaffoldMessenger.of(context);
    if (!conn.isOnline) {
      messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1800),
        content: Text(l10n.disconnectedTitle),
      ));
      return;
    }
    final marks = CaptureMark.forClass(conn.packLabel)
        .where((m) => m != CaptureMark.note)
        .toList();
    if (marks.isEmpty) {
      // An unclassified unit has no script — offering one would invite the
      // mislabelled ground truth this feature exists to prevent.
      messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1800),
        content: Text(l10n.packLabelUnclassified),
      ));
      return;
    }
    // design 0100 §3.1: the unit the script ran against, for the report the
    // finish snackbar offers — taken before the wizard, while it is certain.
    final scriptedId = context.read<TelemetryController>().recordingDeviceId;
    final done = await showCaptureWizard(
      context,
      marks: marks,
      labelFor: (m) => captureMarkLabel(l10n, m),
    );
    if (!done) return;
    messenger.showSnackBar(SnackBar(
      // Long enough to read and reach the button; the Data card's
      // 「回報問題」 row is the way back if it times out.
      duration: const Duration(seconds: 8),
      content: Text(l10n.captureWizardFinished),
      action: SnackBarAction(
        label: l10n.captureWizardReportNow,
        onPressed: () {
          if (!mounted) return;
          unawaited(reportProblem(context,
              deviceId: scriptedId, afterCapture: true));
        },
      ),
    ));
  }

  Future<void> _exportLog() async {
    if (_busy) return;
    // FB-32: say it BEFORE the scope sheet. Otherwise the reporter picks a
    // scope, shares a file, and only we find out it holds nothing.
    // Exactly one "here is what this file is" dialog, either way: off means it
    // carries almost nothing (FB-32), on means it carries the device's own BLE
    // address (FB-37). Both are things the sender should know BEFORE sharing.
    if (context.read<SettingsController>().rawPacketLog) {
      if (!await _confirmRawLogContents()) return;
    } else {
      if (!await _warnRawPacketLogOff()) return;
    }
    if (!mounted) return;
    // The diagnostic log is the one export where "this connection only" is
    // useful — that is the slice we ask a reporter for, since the table
    // accumulates across every connection to every unit the phone has seen.
    final target = await chooseExportScope(context, offerSession: true);
    if (target == null || !mounted) return;
    // design 0097 review: a demo unit has no diagnostic log (LogRepo drops its
    // rows), so a scoped export would be a header describing a unit that does
    // not exist — exactly the kind of file the corpus must never receive.
    if (isDemoDeviceId(target.deviceId)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(milliseconds: 1600),
          content: Text(AppLocalizations.of(context).settingsLogEmpty)));
      return;
    }
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    // Every phone-side fact the file states, read before the first await
    // (design 0100: the writer lives in `export_writers.dart`, shared with the
    // report bundle). 🔴 FB-68: the layout comes from the target — this handler
    // is the one that proved it matters (batch 2026.08.13-001).
    final capture = ExportCapture.of(context, target);
    // iPad popover anchor (D.7): capture before any await invalidates context.
    final origin = sharePositionFromContext(context);
    try {
      final filename = diagnosticLogFileName(target);
      final file = await exportTempFile(filename);
      if (await writeDiagnosticLog(capture, file) == 0) {
        messenger.showSnackBar(SnackBar(duration: const Duration(milliseconds: 1600), content: Text(l10n.settingsLogEmpty)));
        return;
      }
      await shareExportFile(
        file: file,
        filename: filename,
        mimeType: 'text/plain',
        subject: l10n.settingsExportSubjectDiagLog(capture.appName),
        sharePositionOrigin: origin,
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(duration: const Duration(milliseconds: 1600), content: Text(l10n.commonExportFailed('$e'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }


  /// FB-37 (ruled 2026-07-30: disclose, do not redact). Returns true to export.
  ///
  /// `0x38` is the device reporting its own BLE address as ASCII, so a raw
  /// frame dump carries a hardware address — on iOS too, which is why FB-33's
  /// "only Android exposes a MAC" premise did not cover this. Twelve distinct
  /// addresses already sit across fifteen collected captures.
  ///
  /// Redaction was considered and rejected: the frame is XOR-checksummed, so
  /// substituting the payload either breaks the checksum (our own corruption
  /// becomes indistinguishable from real corruption) or requires forging it,
  /// which would put bytes the device never sent into a file we treat as
  /// evidence. Dropping the whole frame is clean but costs the register.
  ///
  /// So the file keeps the address and the sender is told, once, that it is
  /// there — because the realistic harm is not that the address exists (a BLE
  /// peripheral broadcasts it continuously to anyone in range) but that a file
  /// tying it to a named reporter could be posted somewhere permanent.
  Future<bool> _confirmRawLogContents() async {
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.rawLogContentsDialogTitle),
        content: SingleChildScrollView(
          // Owner ruling 2026-12-24 (review Q8): what else in the file
          // identifies someone, told to the sender before it leaves.
          child: Text(
            '${l10n.rawLogContentsDialogBody}\n\n${l10n.exportIdentifiersNote}',
            style: TextStyle(color: ctx.colors.muted, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.rawLogContentsContinue),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// FB-32 §3.2. Returns true to carry on with the export.
  ///
  /// Enabling deliberately CANCELS the export instead of continuing: the rows
  /// do not exist yet, so carrying on would hand the user an equally empty file
  /// while making them believe the problem was solved — worse than not warning
  /// at all.
  Future<bool> _warnRawPacketLogOff() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final settings = context.read<SettingsController>();
    final choice = await showDialog<_RawLogChoice>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.rawLogOffDialogTitle),
        content: SingleChildScrollView(
          // Owner ruling 2026-12-24 (review Q8): what else in the file
          // identifies someone, told to the sender before it leaves.
          child: Text(
            '${l10n.rawLogOffDialogBody}\n\n${l10n.exportIdentifiersNote}',
            style: TextStyle(color: ctx.colors.muted, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(_RawLogChoice.exportAnyway),
            child: Text(l10n.rawLogOffExportAnyway),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(_RawLogChoice.enable),
            child: Text(l10n.rawLogOffEnable),
          ),
        ],
      ),
    );
    if (choice == _RawLogChoice.enable) {
      await settings.setRawPacketLog(true);
      messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 3200),
        content: Text(l10n.rawLogEnabledSnack),
      ));
      return false;
    }
    return choice == _RawLogChoice.exportAnyway;
  }

  Future<void> _clearLog() async {
    final tele = context.read<TelemetryController>();
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final ok = await _confirm(
      context,
      title: l10n.settingsClearLogTitle,
      body: l10n.settingsClearLogBody,
      danger: true,
      confirmLabel: l10n.settingsClearConfirm,
    );
    if (!ok) return;
    await tele.clearLog();
    messenger.showSnackBar(SnackBar(duration: const Duration(milliseconds: 1600), content: Text(l10n.settingsLogCleared)));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    final l10n = AppLocalizations.of(context);
    return IndustrialCard(
      heading: l10n.settingsDiagnosticsHeading,
      headingIcon: Icons.bug_report_outlined,
      child: Column(
        children: [
          SettingsRow(
            label: l10n.settingsRawPacketLogLabel,
            sub: l10n.settingsRawPacketLogSub,
            info: l10n.settingsRawPacketLogInfo,
            subHighlight: true,
            trailing: _Toggle(
              value: s.rawPacketLog,
              onChanged: s.setRawPacketLog,
            ),
          ),
          // Owner ruling 2026-12-24 (review Q11): the device page's mark bar
          // is opt-in, default off. Directly under the raw-log row because it
          // depends on it — a mark with no packets beside it correlates with
          // nothing (`capture_mark_bar.dart`). With the raw log off the row
          // keeps showing the STORED switch, cannot be flipped, and its sub
          // line says why — the multi-link row's shape: a greyed switch under
          // its usual caption reads as broken.
          SettingsRow(
            label: l10n.settingsShowMarkBarLabel,
            sub: s.rawPacketLog
                ? l10n.settingsShowMarkBarSub
                : l10n.settingsShowMarkBarNeedsRawLog,
            info: l10n.settingsShowMarkBarInfo,
            subHighlight: !s.rawPacketLog,
            trailing: _Toggle(
              value: s.showMarkBar,
              onChanged: s.rawPacketLog ? s.setShowMarkBar : null,
            ),
          ),
          SettingsRow(
            label: l10n.settingsLogMaxSizeLabel,
            sub: l10n.settingsLogMaxSizeSub,
            trailing: SegmentedControl<int>(
              selected: s.logMaxBytes,
              onChanged: s.setLogMaxBytes,
              options: [
                (value: 50 * 1024 * 1024, label: '50 MB'),
                (value: 100 * 1024 * 1024, label: '100 MB'),
                (
                  value: AppSettings.unlimitedLogBytes,
                  label: l10n.settingsLogMaxUnlimited,
                ),
              ],
            ),
          ),
          // The guided capture run lives in Diagnostics rather than on the
          // dashboard because it is a deliberate procedure, not a quick action —
          // the dashboard bar covers spontaneous marking.
          SettingsLinkRow(
            icon: Icons.assignment_turned_in_outlined,
            label: l10n.captureWizardTitle,
            onTap: _runCaptureWizard,
          ),
          if (showConnectionPriorityRow)
            SettingsLinkRow(
              icon: Icons.speed_outlined,
              label: l10n.settingsConnPriorityRow(connectionPriorityLabel(
                  l10n, context.watch<SettingsController>().linkPace)),
              onTap: _pickConnectionPriority,
            ),
          SettingsLinkRow(
            icon: Icons.file_download_outlined,
            label: l10n.settingsExportLogLabel,
            onTap: _exportLog,
            trailing: _busy ? const _SmallSpinner() : null,
          ),
          SettingsLinkRow(
            icon: Icons.delete_outline,
            label: l10n.settingsClearLogLabel,
            onTap: _clearLog,
            last: true,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 關於 / About
// ---------------------------------------------------------------------------

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  // Shared with the Play listing row and the launch notice (review Q4), so
  // all three open a URL — and fall back to copying it — the same way.
  Future<void> _copy(BuildContext context, String url) =>
      openExternalUrlOrCopy(context, url);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final config = AppConfigScope.of(context);
    return IndustrialCard(
      heading: l10n.settingsAboutHeading,
      child: Column(
        children: [
          SettingsRow(
            label: l10n.settingsVersionLabel,
            sub: l10n.settingsVersionSub(
              config.appName,
              config.edition.label(l10n),
            ),
            trailing: FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (context, snap) {
                final v = snap.hasData
                    ? 'v${snap.data!.version} (+${snap.data!.buildNumber})'
                    : '…';
                return Text(
                  v,
                  style: AppTextStyles.mono(context).copyWith(
                    color: context.colors.muted,
                  ),
                );
              },
            ),
          ),
          // Android-only: iOS updates come via TestFlight / the App Store, and
          // GitHub releases carry only the Android APK, so hide this on iOS.
          //
          // design 0092 §8.1: also hidden when the edition has no release
          // channel of its own. The row would otherwise offer a DIFFERENT app
          // as this one's update.
          //
          // Owner ruling 2026-12-24 (review Q4): a build whose channel moved to
          // Google Play gets a row that opens the listing INSTEAD. The GitHub
          // check behind 「檢查更新」 would answer "up to date" for ever, since
          // GitHub Releases stopped at v0.7.50.
          if (!Platform.isIOS && config.movedToPlayStoreUrl != null)
            SettingsLinkRow(
              key: const ValueKey('settings-play-update'),
              icon: Icons.system_update_alt,
              label: l10n.settingsStoreUpdateLabel,
              sub: l10n.settingsStoreUpdateSub,
              onTap: () => _copy(context, config.movedToPlayStoreUrl!),
            )
          else if (!Platform.isIOS && config.updateRepo != null)
            SettingsLinkRow(
              key: const ValueKey('settings-check-update'),
              icon: Icons.system_update_alt,
              label: l10n.settingsCheckUpdateLabel,
              onTap: () => runUpdateCheck(context, manual: true),
            ),
          SettingsLinkRow(
            icon: Icons.code,
            label: l10n.settingsGithubLabel,
            onTap: () => _copy(context, kGithubUrl),
          ),
          SettingsLinkRow(
            icon: Icons.description_outlined,
            label: l10n.settingsProtocolDocLabel,
            onTap: () => _copy(context, kProtocolUrl),
          ),
          // pro design 0110: EJ AUTO WORKSHOPS and MOOOORE.
          const PartnersRow(),
          // pro design 0109: drawn only when the build carries the list.
          const ThanksListRow(),
          SettingsLinkRow(
            icon: Icons.link,
            label: l10n.settingsCopyrightLabel,
            onTap: () => _showAbout(context),
            last: true,
          ),
        ],
      ),
    );
  }
}

void _showAbout(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  unawaited(showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: context.colors.panel,
      title: Text(l10n.settingsAboutDialogTitle, style: const TextStyle(fontSize: 17)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.settingsAboutDialogBody,
              style: TextStyle(
                  fontSize: 12.5, height: 1.7, color: context.colors.muted),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppSemantics.warn.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                border: Border.all(color: AppSemantics.warn.withValues(alpha: 0.28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 15, color: AppSemantics.warn),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.settingsAboutDialogWarning,
                      style: const TextStyle(
                          fontSize: 11, height: 1.5, color: AppSemantics.warn),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(l10n.commonClose, style: TextStyle(color: context.accent.accent)),
        ),
      ],
    ),
  ));
}

// ---------------------------------------------------------------------------
// shared small bits
// ---------------------------------------------------------------------------

/// Compact themed switch used by the settings rows.
///
/// A null [onChanged] renders the switch disabled but still shows its value —
/// used where a setting exists and is stored, but the platform cannot honour
/// it. Showing it disabled beats hiding it: a user who has heard of the feature
/// and cannot find it assumes they are looking in the wrong place, whereas a
/// greyed row with a reason is an answer. The stored value is left alone so the
/// choice survives a move to a platform that does support it.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Switch(
      value: value,
      onChanged: onChanged,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

class _SmallSpinner extends StatelessWidget {
  const _SmallSpinner();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: context.accent.accent),
    );
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  bool danger = false,
  String? confirmLabel,
}) async {
  final l10n = AppLocalizations.of(context);
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: context.colors.panel,
      title: Text(title, style: const TextStyle(fontSize: 17)),
      content: Text(
        body,
        style: TextStyle(
            fontSize: 12.5, height: 1.6, color: context.colors.muted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.commonCancel, style: TextStyle(color: context.colors.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            confirmLabel ?? l10n.commonConfirm,
            style: TextStyle(color: danger ? AppSemantics.danger : context.accent.accent),
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// FB-32: what the "raw packet log is off" dialog resolved to. Dismissing it
/// yields null, which cancels — an accidental tap outside must not ship a file
/// the user was just told is nearly empty.
enum _RawLogChoice { exportAnyway, enable }

/// The six accent themes, as swatches (design 0064 Phase 1).
///
/// 🔴 **Its own row, not a `trailing` slot.** Six 40×40 dp targets are 240 dp
/// wide before any gaps — wider than the trailing column on any phone. Shrinking
/// them to fit is the move this project has already been punished for: FB-70 was
/// a fully working rename feature behind a 14×14 dp hit box, and users deleted
/// and re-added devices rather than find it. The SWATCH is 22 dp because that is
/// what reads as a colour chip; the TARGET around it is 40.
///
/// 🔑 **Each swatch shows TWO colours, and that is the point.** Owner ruling
/// 2026-08-15 (design 0064 §0.1): the unit here is a THEME — `accent` plus
/// `accentSecondary` — because those two are the pair a chart draws its voltage
/// and temperature series with (§0.5 Q3). A single-colour chip would say the
/// user is picking one colour, and then the temperature line changing would look
/// like a bug.
class _AccentThemeRow extends StatelessWidget {
  const _AccentThemeRow();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final s = context.watch<SettingsController>();
    // NULL means "never chosen", which renders as amber — see
    // `AppSettings.accentThemeId`. Resolving it here keeps the selected ring on
    // the amber swatch for a fresh install without writing a value to say so.
    final current = AccentTheme.byId(s.settings.accentThemeId) ?? AccentTheme.amber;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 2),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.settingsAccentThemeLabel,
              style: TextStyle(fontSize: 13.5, color: colors.text)),
          const SizedBox(height: 2),
          Text(l10n.settingsAccentThemeSub,
              style: TextStyle(fontSize: 11, color: colors.muted)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final t in AccentTheme.all)
                _Swatch(
                  theme: t,
                  selected: t.id == current.id,
                  label: _accentThemeName(l10n, t.id),
                  onTap: () => s.setAccentTheme(t.id),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The localized name of an accent theme id.
///
/// A `switch` on the id rather than a field on [AccentTheme]: the theme table is
/// `const` and shared with the export header, which must stay machine-stable
/// ASCII (`theme: …` is read by the corpus tools). Names are for humans and move
/// with the locale; ids do not move at all.
String _accentThemeName(AppLocalizations l10n, String id) => switch (id) {
      'amber' => l10n.accentThemeAmber,
      'azure' => l10n.accentThemeAzure,
      'violet' => l10n.accentThemeViolet,
      'magenta' => l10n.accentThemeMagenta,
      'lime' => l10n.accentThemeLime,
      'teal' => l10n.accentThemeTeal,
      // An id the build does not know cannot be drawn honestly, and the picker
      // is not where that should be discovered — `AccentTheme.byId` already
      // falls back to amber for it. Shown raw so it is visible rather than
      // silently mislabelled.
      _ => id,
    };

/// One theme chip: [AccentTheme.accent] as the disc, [AccentTheme.accentSecondary]
/// as the inner dot, a ring when selected.
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.theme,
    required this.selected,
    required this.label,
    required this.onTap,
  });

  final AccentTheme theme;
  final bool selected;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: label,
      selected: selected,
      button: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          // 🔴 40×40, and the swatch inside is 22 — see [_AccentThemeRow].
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: theme.accent,
                  shape: BoxShape.circle,
                  border: Border.all(
                    // The ring is the ONLY selection marker, so it is drawn in
                    // the text colour rather than in the accent: a ring in the
                    // swatch's own colour would vanish on that swatch.
                    color: selected ? colors.text : colors.line,
                    width: selected ? 2.5 : 1,
                  ),
                ),
                child: Center(
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: theme.accentSecondary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
