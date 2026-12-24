// The data card of the settings screen.
// Moved out of settings_screen.dart unchanged (design 0118 S1). A `part`, so
// the names stay private to that screen.
part of 'settings_screen.dart';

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
