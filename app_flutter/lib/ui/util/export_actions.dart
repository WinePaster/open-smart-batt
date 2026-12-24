/// OpenSmartBatt — the exports a user starts from Settings, and what they are
/// told about a log before it leaves the phone.
///
/// Extracted from the settings screen (design 0118 S2). "Report a problem"
/// (`report_problem.dart`) sends the same two files in one zip, so the two
/// things both have to say are here once: [rawLogNotice] and
/// [turnOnRawPacketLog]. Writing the files is `export_writers.dart`.
///
/// The caller owns its spinner and its own "already running" guard; `onBusy`
/// brackets the work after the user's last decision. It is also called when the
/// screen that started the export is gone, so it has to check `mounted`.
library;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../../demo/demo.dart';
import '../../state/state.dart';
import '../../theme/app_theme.dart';
import 'export_scope.dart';
import 'export_share.dart';
import 'export_writers.dart';

/// What the sender is told about the diagnostic log: that it carries the unit's
/// own Bluetooth address (FB-37) when raw frames are in it, or that it holds
/// next to nothing (FB-32) when they are not.
({String title, String body}) rawLogNotice(
  AppLocalizations l10n, {
  required bool rawFrames,
}) =>
    rawFrames
        ? (
            title: l10n.rawLogContentsDialogTitle,
            body: l10n.rawLogContentsDialogBody,
          )
        : (title: l10n.rawLogOffDialogTitle, body: l10n.rawLogOffDialogBody);

/// Turns raw logging on and says so.
///
/// The export or report that led here stops: the rows do not exist yet, so
/// carrying on would hand over an equally empty log while implying the gap was
/// fixed (FB-32 §3.2).
Future<void> turnOnRawPacketLog(
  SettingsController settings,
  ScaffoldMessengerState messenger,
  AppLocalizations l10n,
) async {
  await settings.setRawPacketLog(true);
  messenger.showSnackBar(SnackBar(
    duration: const Duration(milliseconds: 3200),
    content: Text(l10n.rawLogEnabledSnack),
  ));
}

/// Every history row of the chosen unit, or of all of them, as one CSV.
Future<void> exportAllData(
  BuildContext context, {
  void Function(bool busy)? onBusy,
}) async {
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
  if (target == null || !context.mounted) return;
  onBusy?.call(true);
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  // Every phone-side fact the file states, read before the first await
  // (the writer is in `export_writers.dart`, shared with the report bundle).
  // The layout comes from the target — FB-68.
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
      messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(l10n.commonNoRecordsToExport),
      ));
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
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 1600),
      content: Text(l10n.commonExportFailed('$e')),
    ));
  } finally {
    onBusy?.call(false);
  }
}

/// The diagnostic log of the chosen unit, connection, or all of them.
Future<void> exportDiagnosticLog(
  BuildContext context, {
  void Function(bool busy)? onBusy,
}) async {
  // FB-32: say it BEFORE the scope sheet. Otherwise the reporter picks a
  // scope, shares a file, and only we find out it holds nothing.
  // Exactly one "here is what this file is" dialog, either way: off means it
  // carries almost nothing (FB-32), on means it carries the device's own BLE
  // address (FB-37). Both are things the sender should know BEFORE sharing.
  if (context.read<SettingsController>().rawPacketLog) {
    if (!await _confirmRawLogContents(context)) return;
  } else {
    if (!await _warnRawPacketLogOff(context)) return;
  }
  if (!context.mounted) return;
  // The diagnostic log is the one export where "this connection only" is
  // useful — that is the slice we ask a reporter for, since the table
  // accumulates across every connection to every unit the phone has seen.
  final target = await chooseExportScope(context, offerSession: true);
  if (target == null || !context.mounted) return;
  // design 0097 review: a demo unit has no diagnostic log (LogRepo drops its
  // rows), so a scoped export would be a header describing a unit that does
  // not exist — exactly the kind of file the corpus must never receive.
  if (isDemoDeviceId(target.deviceId)) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(AppLocalizations.of(context).settingsLogEmpty)));
    return;
  }
  onBusy?.call(true);
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  // Every phone-side fact the file states, read before the first await
  // (the writer is in `export_writers.dart`, shared with the report bundle).
  // 🔴 FB-68: the layout comes from the target — this handler is the one that
  // proved it matters (batch 2026.08.13-001).
  final capture = ExportCapture.of(context, target);
  // iPad popover anchor (D.7): capture before any await invalidates context.
  final origin = sharePositionFromContext(context);
  try {
    final filename = diagnosticLogFileName(target);
    final file = await exportTempFile(filename);
    if (await writeDiagnosticLog(capture, file) == 0) {
      messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(l10n.settingsLogEmpty),
      ));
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
    messenger.showSnackBar(SnackBar(
      duration: const Duration(milliseconds: 1600),
      content: Text(l10n.commonExportFailed('$e')),
    ));
  } finally {
    onBusy?.call(false);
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
Future<bool> _confirmRawLogContents(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final notice = rawLogNotice(l10n, rawFrames: true);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(notice.title),
      content: SingleChildScrollView(
        // Owner ruling 2026-12-24 (review Q8): what else in the file
        // identifies someone, told to the sender before it leaves.
        child: Text(
          '${notice.body}\n\n${l10n.exportIdentifiersNote}',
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

/// FB-32: what the "raw packet log is off" dialog resolved to. Dismissing it
/// yields null, which cancels — an accidental tap outside must not ship a file
/// the user was just told is nearly empty.
enum _RawLogChoice { exportAnyway, enable }

/// FB-32 §3.2. Returns true to carry on with the export.
///
/// Enabling deliberately CANCELS the export instead of continuing: the rows
/// do not exist yet, so carrying on would hand the user an equally empty file
/// while making them believe the problem was solved — worse than not warning
/// at all.
Future<bool> _warnRawPacketLogOff(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final notice = rawLogNotice(l10n, rawFrames: false);
  final messenger = ScaffoldMessenger.of(context);
  final settings = context.read<SettingsController>();
  final choice = await showDialog<_RawLogChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(notice.title),
      content: SingleChildScrollView(
        // Owner ruling 2026-12-24 (review Q8): what else in the file
        // identifies someone, told to the sender before it leaves.
        child: Text(
          '${notice.body}\n\n${l10n.exportIdentifiersNote}',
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
    await turnOnRawPacketLog(settings, messenger, l10n);
    return false;
  }
  return choice == _RawLogChoice.exportAnyway;
}
