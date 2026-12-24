// The connection card of the settings screen.
// Moved out of settings_screen.dart unchanged (design 0118 S1). A `part`, so
// the names stay private to that screen.
part of 'settings_screen.dart';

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
