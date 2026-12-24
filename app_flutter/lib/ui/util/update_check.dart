/// OpenSmartBatt — run a GitHub update check and prompt the user.
///
/// Shared by the manual "檢查更新" button (Settings → 關於) and the silent
/// on-launch check. Never auto-installs: on a newer release it offers to open
/// the download page in the browser.
///
/// Owner ruling 2026-12-24 (review Q4): a build whose config names
/// [AppConfig.movedToPlayStoreUrl] never reaches GitHub at all — the launch
/// shows [showPlayStoreMovedNotice] instead, and Settings opens the listing.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_config.dart';
import '../../data/data.dart';
import '../../theme/app_theme.dart';

/// Tests force the platform; on a device the on-launch check is Android-only.
@visibleForTesting
bool? debugLaunchUpdateIsAndroid;

/// The on-launch update step, called once per cold start from the app shell.
///
/// Android only: iOS updates arrive via TestFlight / the App Store, and GitHub
/// releases carry only the Android APK, so an in-app GitHub prompt on iOS would
/// point at an APK the user cannot install.
///
/// 🔴 [AppConfig.movedToPlayStoreUrl] wins over [AppConfig.updateRepo]: with a
/// Play listing configured, GitHub is not asked at all (its `releases/latest`
/// stopped at v0.7.50 and would only ever say "up to date"); the one-time
/// [showPlayStoreMovedNotice] runs instead.
Future<void> runLaunchUpdateCheck(BuildContext context) async {
  if (!(debugLaunchUpdateIsAndroid ?? Platform.isAndroid)) return;
  final playUrl = AppConfigScope.of(context).movedToPlayStoreUrl;
  if (playUrl != null) {
    await showPlayStoreMovedNotice(context, playUrl);
    return;
  }
  await runUpdateCheck(context, manual: false);
}

/// The "seen it" marker for the Play notice, per INSTALLED version.
///
/// An [AckMarker] file, like the disclaimer and the vehicles hint, so it costs
/// no schema migration. Keyed by version so a side-loaded user who later
/// installs another GitHub APK is told once more — the advice is still true and
/// they have just shown they are still side-loading — while one who stays put
/// is not nagged on every cold start (the old update dialog's cadence).
AckMarker playStoreMovedMarker(String version) =>
    AckMarker('play_store_moved_ack_v1_$version');

/// Owner ruling 2026-12-24 (review Q4): tell a side-loaded (GitHub APK) user
/// that new versions are published on Google Play, once per installed version.
///
/// The copy promises that installing from Play keeps their records; that holds
/// because the GitHub APK and the Play build are signed with the same key
/// (`.github/workflows/release.yml`, above the Play AAB step).
Future<void> showPlayStoreMovedNotice(BuildContext context, String url) async {
  String version;
  try {
    version = (await PackageInfo.fromPlatform()).version;
  } catch (_) {
    // Unreadable version: still a stable key, so the notice is not repeated
    // on every launch on a phone where the plugin fails.
    version = 'unknown';
  }
  final marker = playStoreMovedMarker(version);
  if (await marker.acknowledged()) return;
  if (!context.mounted) return;
  final l10n = AppLocalizations.of(context);
  final open = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ctx.colors.panel,
      title: Text(l10n.storeMovedTitle,
          style: TextStyle(fontSize: 16, color: ctx.colors.text)),
      content: SingleChildScrollView(
        child: Text(
          l10n.storeMovedBody,
          style:
              TextStyle(fontSize: 12.5, height: 1.6, color: ctx.colors.muted),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.updateLaterButton,
              style: TextStyle(color: ctx.colors.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(l10n.storeMovedOpenButton,
              style: TextStyle(color: ctx.textColors.accent)),
        ),
      ],
    ),
  );
  // Marked once it has been seen, whichever way it was closed: 「稍後」 means
  // "not now", and the Settings row stays as the way back to the listing.
  await marker.markAcknowledged();
  if (open == true && context.mounted) {
    await openExternalUrlOrCopy(context, url);
  }
}

/// Open [url] in the external browser / store app; if nothing can, copy it and
/// say so. Settings → 關於 opens the project page this way, and the Play
/// listing uses the same path so a phone without a handler still gets the URL.
Future<void> openExternalUrlOrCopy(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse(url),
        mode: LaunchMode.externalApplication);
  } catch (_) {
    opened = false;
  }
  if (!opened) {
    await Clipboard.setData(ClipboardData(text: url));
    messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(l10n.commonOpenBrowserFailed(url))));
  }
}

/// Checks GitHub for a newer release. [manual] true → also surfaces an
/// "already up to date / offline" SnackBar; false (on-launch) → silent unless
/// an update exists.
///
/// Does nothing at all when the edition has no release channel of its own
/// ([AppConfig.updateRepo] null, design 0092 §8.1) — including on the manual
/// path, whose entry row is hidden for the same reason. Checking somebody
/// else's repo would offer the user a DIFFERENT app as "an update".
///
/// Also nothing when [AppConfig.movedToPlayStoreUrl] is set (Owner ruling
/// 2026-12-24, review Q4): neither entry point calls this then, and this guard
/// keeps a future caller from reviving the dead GitHub check by accident.
Future<void> runUpdateCheck(BuildContext context, {required bool manual}) async {
  final config = AppConfigScope.of(context);
  final repo = config.updateRepo;
  if (repo == null || config.movedToPlayStoreUrl != null) return;
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final info = await PackageInfo.fromPlatform();
  final update = await UpdateService(repo: repo).checkForUpdate(info.version);
  if (!context.mounted) return;

  if (update == null) {
    if (manual) {
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1600),
          content: Text(l10n.updateAlreadyLatest),
        ),
      );
    }
    return;
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ctx.colors.panel,
      title: Text(l10n.updateAvailableTitle(update.latestTag),
          style: TextStyle(fontSize: 16, color: ctx.colors.text)),
      content: Text(
        // iOS has no APK side-load flow; show a neutral release-page message
        // instead of the Android "download the APK, install over it" text.
        Platform.isIOS
            ? l10n.updateAvailableBodyIos(info.version)
            : l10n.updateAvailableBody(info.version),
        style: TextStyle(fontSize: 12.5, height: 1.6, color: ctx.colors.muted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(l10n.updateLaterButton,
              style: TextStyle(color: ctx.colors.muted)),
        ),
        TextButton(
          onPressed: () async {
            Navigator.of(ctx).pop();
            // iOS must never open an .apk asset; always use the release page
            // (D.6). Selection extracted to a pure helper for unit-testing.
            final url = updateUrlFor(update, isIOS: Platform.isIOS);
            await launchUrl(Uri.parse(url),
                mode: LaunchMode.externalApplication);
          },
          child: Text(l10n.updateDownloadButton,
              style: TextStyle(color: context.textColors.accent)),
        ),
      ],
    ),
  );
}
