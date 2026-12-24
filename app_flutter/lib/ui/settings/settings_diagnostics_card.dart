// The diagnostics card of the settings screen.
// Moved out of settings_screen.dart unchanged (design 0118 S1). A `part`, so
// the names stay private to that screen.
part of 'settings_screen.dart';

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
    await exportDiagnosticLog(
      context,
      onBusy: (b) {
        if (mounted) setState(() => _busy = b);
      },
    );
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
