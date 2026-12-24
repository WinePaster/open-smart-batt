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

/// FB-32: what the "raw packet log is off" dialog resolved to. Dismissing it
/// yields null, which cancels — an accidental tap outside must not ship a file
/// the user was just told is nearly empty.
enum _RawLogChoice { exportAnyway, enable }
