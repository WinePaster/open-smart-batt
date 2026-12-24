/// OpenSmartBatt — per-edition branding (design 0092 §3.3; design 0003 Phase 2).
///
/// WHAT BELONGS HERE, AND WHAT DOES NOT.
///
/// This holds the strings an edition calls ITSELF by — the name in the title
/// bar, the name on an exported file, the project link, which GitHub repo the
/// update check asks about. Nothing here may change what the app DOES: the same
/// build with a different [AppConfig] must decode the same bytes, write the same
/// database and post the same notifications.
///
/// 🔴 It is NOT the app's identity. Which app this IS — the bundle id, the
/// applicationId, the home-screen label — lives in each repo's own native
/// files (design 0003 §3.4), because that is what the OS installs against and
/// it must be settable without a Dart build. Putting it here as well would give
/// the same fact two homes, and this library has already paid for that mistake.
///
/// ⛔ The on-disk database file name is deliberately NOT here (design 0092 §4.3).
/// Two editions install as two apps with two sandboxes, so the same file name
/// cannot collide; making it configurable would only manufacture a difference
/// somebody has to explain later.
library;

import 'package:flutter/widgets.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';

/// Which edition this build is. Selects the word after the app name in
/// Settings → 版本 ("社群版" vs "專業版") and the edition line under the
/// first-run disclaimer's mark (owner ruling 2026-12-24, review Q7), and
/// nothing else.
enum AppEdition { community, pro }

/// The open build's Google Play listing (package `com.winepaster.openSmartBatt`).
const String kPlayStoreListingUrl =
    'https://play.google.com/store/apps/details?id=com.winepaster.openSmartBatt';

/// Branding for one edition. Build-time constant — never mutated at runtime.
@immutable
class AppConfig {
  const AppConfig({
    required this.appName,
    required this.edition,
    required this.projectUrl,
    required this.updateRepo,
    this.wordmark = 'OPENSMARTBATT',
    this.movedToPlayStoreUrl,
  });

  /// What the app calls itself: title bar, export subjects, notification
  /// titles. Keep it SHORT — it is also the home-screen label's sibling, and
  /// iOS truncates around 12 characters.
  final String appName;

  /// The upper-case brand drawn as a mark: the app-bar brand row and the
  /// first-run disclaimer's heading. Owner ruling 2026-12-24 (review Q7).
  ///
  /// 🔴 Its own field, not `appName.toUpperCase()`. The two were literals in
  /// `main.dart` until then, so the pro build opened on a disclaimer that
  /// said OPENSMARTBATT over 社群自救版 while its own Settings said 專業版 —
  /// and the mark is typography, not a name: `OpenSmartBatt` upper-cased is
  /// the right word only by coincidence, and nothing says another edition's
  /// mark is its name in capitals.
  ///
  /// Optional, defaulting to the open build's mark, so every existing
  /// `AppConfig(...)` keeps compiling and the open build draws exactly what it
  /// drew before. Like [appName], keep it short: the app bar ellipsises it
  /// (FB-108) rather than wrapping.
  final String wordmark;

  /// Community vs pro. See [AppEdition].
  final AppEdition edition;

  /// Public project page — the GitHub row in Settings → 關於.
  final String projectUrl;

  /// `owner/repo` the update check queries on GitHub.
  ///
  /// 🔴 null means DO NOT CHECK, and the "檢查更新" row is hidden. That is not a
  /// cosmetic choice: an edition with no release channel of its own that points
  /// at somebody else's releases is telling the user to download a DIFFERENT
  /// app over the top of this one (design 0092 §8.1).
  final String? updateRepo;

  /// The Google Play listing this side-load channel's users should update from
  /// instead — Owner ruling 2026-12-24 (review Q4).
  ///
  /// 🔴 Non-null means the GitHub check is NEVER made, on launch or from
  /// Settings, whatever [updateRepo] says. GitHub Releases stopped at v0.7.50
  /// (owner rulings 2026-11-11 and 2026-12-01: Android ships through Google
  /// Play only), so `releases/latest` will answer v0.7.50 for ever and the
  /// check would tell every side-loaded user they are up to date. Instead the
  /// launch shows a one-time "new versions are on Google Play" notice and the
  /// Settings row opens this listing.
  ///
  /// Installing from Play over a GitHub APK keeps the data: both are signed
  /// with the same key since v0.6.10 (`.github/workflows/release.yml`, above
  /// the Play AAB step). The copy that points here says so, which is only true
  /// while that stays the case.
  ///
  /// Null — the default, so every other edition's `AppConfig(...)` compiles
  /// unchanged — leaves [updateRepo] in charge exactly as before.
  final String? movedToPlayStoreUrl;

  /// The open build's branding. `bootstrap()`'s default, and the value
  /// [AppConfigScope.of] falls back to when no scope is in the tree — so every
  /// widget test that pumps a screen on its own keeps the open strings.
  static const AppConfig open = AppConfig(
    appName: 'OpenSmartBatt',
    edition: AppEdition.community,
    projectUrl: 'https://github.com/WinePaster/open-smart-batt',
    updateRepo: 'WinePaster/open-smart-batt',
    // Owner ruling 2026-12-24 (review Q4): the side-load channel points at
    // Play. [updateRepo] stays so the GitHub path keeps its one real config
    // shape, but this field takes precedence over it.
    movedToPlayStoreUrl: kPlayStoreListingUrl,
  );

  /// The open build as shipped through Google Play: [open] with NO update
  /// check. Play policy forbids an app from updating itself outside Play, and
  /// the GitHub check offers exactly that (download the APK). Store installs
  /// are updated by the store — which is also why [movedToPlayStoreUrl] is
  /// null here: telling a Play install to go to Play is noise.
  ///
  /// iOS needs no such variant: the on-launch check and the Settings row are
  /// both already Android-only (`root_shell.dart`,
  /// `settings_about_card.dart`).
  static const AppConfig openPlay = AppConfig(
    appName: 'OpenSmartBatt',
    edition: AppEdition.community,
    projectUrl: 'https://github.com/WinePaster/open-smart-batt',
    updateRepo: null,
  );

  /// The open build for a distribution channel, chosen at build time with
  /// `--dart-define=OSB_CHANNEL=<channel>`: empty (the default, GitHub APK /
  /// TestFlight) → [open]; `play` → [openPlay].
  ///
  /// 🔴 Any other value THROWS. A typo must not silently fall back to [open],
  /// because that is the one mistake that ships a Play build which tells users
  /// to side-load an APK over it.
  static AppConfig forChannel(String channel) => switch (channel) {
    '' => open,
    'play' => openPlay,
    _ => throw ArgumentError.value(
      channel,
      'OSB_CHANNEL',
      'unknown distribution channel (expected empty or "play")',
    ),
  };
}

/// Makes the [AppConfig] readable from anywhere under the app shell.
///
/// An `InheritedWidget` rather than a provider ENTRY POINT on purpose: [of]
/// answers with [AppConfig.open] when no scope is above it, so the existing
/// widget tests — which pump individual screens with no composition root — keep
/// compiling and keep asserting the open strings. A `Provider` would have
/// thrown in every one of them.
class AppConfigScope extends InheritedWidget {
  const AppConfigScope({super.key, required this.config, required super.child});

  final AppConfig config;

  /// The branding in scope, or [AppConfig.open] when there is none.
  static AppConfig of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppConfigScope>()?.config ??
      AppConfig.open;

  @override
  bool updateShouldNotify(AppConfigScope oldWidget) =>
      oldWidget.config != config;
}

/// The localized word for an edition, used after the app name in Settings.
extension AppEditionLabel on AppEdition {
  String label(AppLocalizations l10n) => switch (this) {
    AppEdition.community => l10n.editionCommunity,
    AppEdition.pro => l10n.editionPro,
  };
}
