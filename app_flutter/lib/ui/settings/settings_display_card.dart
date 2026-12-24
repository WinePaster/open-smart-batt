// The display card of the settings screen, with its rows and swatches.
// Moved out of settings_screen.dart unchanged (design 0118 S1). A `part`, so
// the names stay private to that screen.
part of 'settings_screen.dart';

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
