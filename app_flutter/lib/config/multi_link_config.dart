/// OpenSmartBatt — multi-link experiment: build flag and the ruled constants
/// (design 0103, owner rulings D1–D7, 2026-11-11).
///
/// ## The flag is COMPILE-TIME, on purpose (0103 §7 Q1 / D4)
///
/// TestFlight's internal and external groups install the SAME binary, and an
/// Android prerelease APK is downloadable by anyone, so a runtime toggle that
/// is merely hidden would still ship the unvalidated multi-link code to every
/// user. With `--dart-define=OSB_MULTILINK=true` absent the experiment does
/// not exist in the build: no switch in Settings, no controller, and every
/// hook in `ConnectionController` stays null — the single-link path is the
/// only path (0103 §3.1.2, pinned by `test/multi_link_off_test.dart`).
///
/// Build the internal test binary with:
///
///     flutter build ios --dart-define=OSB_MULTILINK=true …
library;

/// Whether this build carries the multi-link switch at all.
///
/// 🔵 2026-11-13, design 0103 stage 6 (owner: 「現在多裝置 實驗按鈕要成為常態」):
/// every build carries it by default. It used to exist only in a build made
/// with `--dart-define=OSB_MULTILINK=true`. The SWITCH is a marker file: off
/// keeps the single-link path exactly — §3.1.2, pinned by
/// `multi_link_off_test.dart`. 🔵 2026-12-11, design 0113: a NEW install
/// starts with it on (`AppServices.create`); an upgrade keeps its choice.
/// `--dart-define=OSB_MULTILINK=false` still builds without it.
const bool kMultiLinkBuild =
    bool.fromEnvironment('OSB_MULTILINK', defaultValue: true);

/// What happens to the other live links while a power bank is the primary
/// link (D1: 「我們先假設暫停 真的不行再斷開」).
enum PowerBankOthersMode {
  /// Stop polling, keep the link and its notify subscription (0046a §5.6).
  pause,

  /// Fallback if design 0103 phase 0 shows a paused link drops: disconnect,
  /// reconnect when the power bank is released.
  disconnect,
}

/// Ruled constants. One place, so the D1 fallback and any re-tuning from the
/// field logs (0103 §4) are one-line changes.
abstract final class MultiLinkConfig {
  /// D6 — 「3台如何」. Total links, primary included.
  static const int maxConcurrentLinks = 3;

  /// D1. Switch to [PowerBankOthersMode.disconnect] if phase 0 fails.
  static const PowerBankOthersMode powerBankOthers = PowerBankOthersMode.pause;

  /// D5 ①: the window is the last N keep-alive writes (~1 min at 1 Hz).
  static const int demoteWindowWrites = 60;

  /// D5 ②: mean write time at or above this demotes the link.
  static const int demoteAvgMs = 500;

  /// D5 ⑤: how long a demoted link stays paused before it is retried.
  static const Duration demoteRetryAfter = Duration(minutes: 5);

  /// D5 ⑤: demotions per session after which the link is left out until the
  /// user connects it by hand.
  static const int demoteMaxPerSession = 3;

  /// How often the demotion rule is evaluated.
  static const Duration demoteCheckEvery = Duration(seconds: 10);

  /// A paused link (D5 demotion or D1 power-bank pause) still writes one poll
  /// this often, instead of going silent. 2026.11.16/006 §3.1: a 0169
  /// capacitor (016902170000262) on iOS dropped the link 3/3 at ~240 s after
  /// the last write, while still pushing ~600 samples/min — so "pause the
  /// poll" with zero writes was really "disconnect, reconnect ~30 s later".
  /// 60 s keeps a 4× margin under that 240 s; one write a minute is nothing
  /// next to the 1 Hz the pause exists to take off the shared GATT queue.
  /// Owner ruling 2026-11-16 (「先保守處理」).
  static const Duration pausedKeepAliveEvery = Duration(seconds: 60);

  /// Backoff for a secondary link that failed to connect or dropped.
  static const Duration secondaryRetryBase = Duration(seconds: 30);
  static const Duration secondaryRetryCap = Duration(minutes: 5);

  /// 2026.11.12/004 (owner ruling 2026-11-13, option a): only a unit seen
  /// within this window — in a scan, or live on a link — may take a secondary
  /// slot. With twelve saved units the slots used to go to the three most
  /// recently SEEN (`last_seen DESC`), absent or not, and an absent one retries
  /// forever without yielding while the units in front of the user wait.
  static const Duration presenceWindow = Duration(minutes: 3);

  /// How often the controller may run its own short scan to find nearby
  /// units while a slot is free (foreground, no device page on screen).
  static const Duration presenceScanEvery = Duration(seconds: 60);

  /// Length of that scan. Short: it only has to catch one advertisement.
  static const Duration presenceScanTimeout = Duration(seconds: 4);

  /// A unit that is there answers a connect within this time: of 1,790 connects
  /// in the field logs that users asked for and that were answered, half took
  /// 0.2 s and 97 % less than this. Longer would come too late: a user who
  /// gives up on a unit that is not there opens the next one from here on (32
  /// of 40 times within the 10 s an attempt lasts on an iPhone).
  static const Duration answersWithin = Duration(seconds: 2);

  /// Marker files (`AckMarker`), not settings columns: the experiment must
  /// not change the database schema, or installing a normal build over this
  /// one would be a schema DOWNGRADE.
  ///
  /// The `experiment` in [enabledMarker]'s name is history (0103 started as
  /// an experiment). ⛔ Do not rename it: a new name reads as "no marker",
  /// i.e. it would switch off everyone who has it on (design 0113 §2.3).
  static const String enabledMarker = 'multilink_experiment_on';
  static const String skipPowerBankPromptMarker =
      'multilink_powerbank_prompt_skip';
}
