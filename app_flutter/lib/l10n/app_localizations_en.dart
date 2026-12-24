// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get commonCancel => 'Cancel';

  @override
  String get commonConfirm => 'OK';

  @override
  String get commonContinue => 'Continue';

  @override
  String get commonClose => 'Close';

  @override
  String get commonNormal => 'Normal';

  @override
  String get commonWarning => 'Warning';

  @override
  String get commonCutOff => 'Cut-off';

  @override
  String get commonAntiTheft => 'Anti-theft';

  @override
  String get commonReleaseCutOff => 'Restore Power';

  @override
  String get commonNoRecordsToExport => 'No records to export';

  @override
  String commonExportFailed(String error) {
    return 'Export failed: $error';
  }

  @override
  String commonOpenBrowserFailed(String url) {
    return 'Could not open browser; link copied: $url';
  }

  @override
  String get relativeNever => 'Never connected';

  @override
  String get relativeJustNow => 'Just now';

  @override
  String relativeSecondsAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count seconds ago',
      one: '1 second ago',
    );
    return '$_temp0';
  }

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minutes ago',
      one: '1 minute ago',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours ago',
      one: '1 hour ago',
    );
    return '$_temp0';
  }

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days ago',
      one: '1 day ago',
    );
    return '$_temp0';
  }

  @override
  String get navHome => 'Home';

  @override
  String get navDevices => 'Devices';

  @override
  String get navDashboard => 'Devices';

  @override
  String get navHistory => 'History';

  @override
  String get navSettings => 'Settings';

  @override
  String get disclaimerCommunityEdition =>
      'Community Self-Help Edition · COMMUNITY EDITION';

  @override
  String get disclaimerProEdition => 'PRO EDITION';

  @override
  String get disclaimerBodyPara1 =>
      'This app is an open-source tool independently developed by the community, based on public reverse-engineering research, communicating over Bluetooth with the RCE smart capacitor/battery you already own.';

  @override
  String get disclaimerBodyPara2 =>
      'This project is NOT an official RCE product and has no affiliation with the manufacturer; it is intended solely for personal, non-commercial use by owners who have purchased the hardware.';

  @override
  String get disclaimerDoNotRelock =>
      'After clearing the power cut-off, do not re-lock; the device\'s own over-voltage / under-voltage / over-temperature protections remain active.';

  @override
  String get disclaimerAcknowledgeButton => 'I understand, get started';

  @override
  String get disclaimerViewGithub => 'View GitHub project and docs';

  @override
  String get updateAlreadyLatest =>
      'Already up to date (or temporarily offline)';

  @override
  String updateAvailableTitle(String tag) {
    return 'New version available $tag';
  }

  @override
  String updateAvailableBody(String version) {
    return 'Current version v$version. Download the latest APK from GitHub and install it over this one; your history and settings are kept.';
  }

  @override
  String updateAvailableBodyIos(String version) {
    return 'Current version v$version. Open the GitHub release page to view the latest version and installation notes.';
  }

  @override
  String get updateLaterButton => 'Later';

  @override
  String get updateDownloadButton => 'Download';

  @override
  String get storeMovedTitle => 'New versions now come from Google Play';

  @override
  String get storeMovedBody =>
      'This copy was installed from GitHub and will not receive any more updates. Please install new versions from Google Play instead: both are signed with the same key, so installing from Google Play updates this app in place. There is no need to remove it first, and your history and settings are kept.';

  @override
  String get storeMovedOpenButton => 'Open Google Play';

  @override
  String dashboardDeviceTypeDetected(String type) {
    return 'Detected: $type';
  }

  @override
  String get dashboardDeviceTypeSupercapacitor => 'Supercapacitor';

  @override
  String get dashboardDeviceTypeSmartBattery => 'Smart Battery';

  @override
  String get dashboardDeviceTypeBlackBox => 'Black Box';

  @override
  String get dashboardDeviceTypePowerBank => 'Power Bank';

  @override
  String get dashboardDeviceTypeRceDevice => 'RCE Device';

  @override
  String dashboardDeviceTypeWithName(String type, String name) {
    return '$type ($name)';
  }

  @override
  String get dashboardReadoutsHeading => 'Live Readings';

  @override
  String get dashboardReadoutTemperatureLabel => 'Temperature';

  @override
  String get dashboardReadoutSvltLabel => 'Secondary Voltage';

  @override
  String get dashboardReadoutCurrentLabel => 'Main Current';

  @override
  String get dashboardReadoutSohLabel => 'Health SOH';

  @override
  String get dashboardSerialLabel => 'Serial No.';

  @override
  String get dashboardDvolHeading => 'Per-Cell Voltage';

  @override
  String get dashboardDvolPendingNote =>
      'Per-cell voltages are streaming, but the voltage-scaling factor (VADJ) has not been received yet, so the calibrated values will appear once it arrives.';

  @override
  String dashboardTelemetryStale(String age) {
    return 'Readings paused · last update $age';
  }

  @override
  String get captureMarkHeading => 'Mark what you are doing';

  @override
  String get captureMarkSub =>
      'Marks the current situation in the log, to match it to readings.';

  @override
  String captureMarkSaved(String label) {
    return 'Marked: $label';
  }

  @override
  String get captureMarkPbOutA => 'Type-A output only';

  @override
  String get captureMarkPbOutC5v => 'Type-C output (5 V)';

  @override
  String get captureMarkPbOutCPd => 'Type-C output (PD)';

  @override
  String get captureMarkPbOutBoth => 'Both ports output';

  @override
  String get captureMarkPbIn => 'Charging input only';

  @override
  String get captureMarkPbIdle => 'Everything unplugged';

  @override
  String get captureMarkPackIdle => 'Idle (not charging or loaded)';

  @override
  String get captureMarkPackCharging => 'Charging';

  @override
  String get captureMarkPackLoad => 'Under load';

  @override
  String get captureMarkNote => 'Custom note';

  @override
  String get captureWizardTitle => 'Guided capture';

  @override
  String get captureWizardSub =>
      'Walks through the standard script, holding each state long enough to be usable.';

  @override
  String captureWizardStep(int n, int total) {
    return 'Step $n of $total';
  }

  @override
  String captureWizardHold(int seconds) {
    return 'Hold this state… $seconds s';
  }

  @override
  String get captureWizardHoldDone => 'Long enough — you can move on';

  @override
  String get captureWizardNext => 'Done';

  @override
  String get captureWizardSkip => 'Skip';

  @override
  String get captureWizardAbort => 'Stop';

  @override
  String get captureWizardFinished =>
      'Capture finished. Tap “Report now” to send it to us.';

  @override
  String get dashboardProtectionHeading => 'Protection Status / Mode';

  @override
  String get gaugePvltLabel => 'Primary Voltage';

  @override
  String get blackBoxVoltageLabel => 'Battery Voltage';

  @override
  String get gaugeSohUnknown => 'SOH --';

  @override
  String gaugeSohValue(int soh, String label) {
    return 'SOH $soh% · Health $label';
  }

  @override
  String get gaugeSohLabelGood => 'Good';

  @override
  String get gaugeSohLabelFair => 'Fair';

  @override
  String get gaugeSohLabelDegraded => 'Degraded';

  @override
  String get disconnectedTitle => 'No device connected';

  @override
  String get disconnectedBody =>
      'Reconnect to a saved device, or scan for nearby RCE devices.';

  @override
  String get disconnectedQuickSelectHeading => 'Quick Select';

  @override
  String get disconnectedScanButton => 'Scan other devices';

  @override
  String get disconnectedConnecting => 'Connecting…';

  @override
  String disconnectedRetrying(int attempt, int max) {
    return 'Reconnecting… (attempt $attempt of $max)';
  }

  @override
  String get disconnectedRetryingBody =>
      'The device did not answer. Waiting before the next attempt — this is normal on a link that has just dropped.';

  @override
  String get disconnectedAutoConnecting =>
      'Waiting for the device to come back…';

  @override
  String disconnectedAutoConnectingBody(int minutes) {
    return 'The link dropped, so iOS is watching for this device and will connect the moment it is in range. This can take up to $minutes minutes. You can keep waiting, or scan for it yourself below.';
  }

  @override
  String get disconnectedStalledTitle => 'Connected, but no data';

  @override
  String disconnectedStalledBody(int attempts) {
    return 'Tried $attempts times.';
  }

  @override
  String get disconnectedStalledHint =>
      'Leaving and coming back retries automatically. If that fails, close the app and reopen.';

  @override
  String get disconnectedStalledRetry => 'Try again';

  @override
  String get disconnectedGaveUpTitle => 'Could not connect to this device';

  @override
  String get disconnectedGaveUpBody =>
      'Several attempts went by without a connection, so it has stopped trying.';

  @override
  String get disconnectedGaveUpHint =>
      'Nothing more happens on its own from here. Check the unit is nearby and powered, then try again — or scan for it below.';

  @override
  String get disconnectedGaveUpAutoConnect =>
      'The device was left to come back on its own and never reappeared, so it has stopped waiting.';

  @override
  String get disconnectedGaveUpRadioHint =>
      'Nothing more happens on its own from here. Sort out the Bluetooth problem above first — connecting and scanning will both keep failing until it is fixed.';

  @override
  String get disconnectedWrongDeviceHint =>
      'The saved entry is pointing at another unit with the same name. Scan again and pick the right one, or remove this entry and add it back.';

  @override
  String quickPickLastSoc(String value) {
    return 'Last $value%';
  }

  @override
  String quickPickLastValue(String value) {
    return 'Last $value V';
  }

  @override
  String get statusBadgeRunModeLabel => 'Run Mode';

  @override
  String get statusBadgeCapacitorLabel => 'Capacitor Status';

  @override
  String get statusBadgeCapacitorUnknown => 'Unrecognised';

  @override
  String get statusBadgeCapacitorSelfCheck => 'Self-check';

  @override
  String get statusBadgeCapacitorSelfCheckFailed => 'Self-check failed';

  @override
  String get statusBadgeCutOffOn => 'On';

  @override
  String get statusBadgeCutOffOff => 'Off';

  @override
  String get controlDetectCapacitor => 'Check Capacitor';

  @override
  String get statusAdvisoryCapacitorUnknown =>
      'This unit is reporting a status this app does not recognise. It may be normal. Please export the diagnostic log (Settings) and send it to us — the log carries the detail we need.';

  @override
  String get statusAdvisoryThresholdBreach =>
      'A live reading is outside the warning range (over-voltage / under-voltage / over-temperature). This is computed by the app, not a fault reported by the device.';

  @override
  String get statusAdvisoryCapacitorSelfCheck =>
      'A self-check is running. While it runs the unit\'s voltage readings drop well below normal and the app does not treat them as a fault. Please leave the unit connected.';

  @override
  String get statusAdvisoryCapacitorSelfCheckFailed =>
      'The capacitor reports that its self-check did not pass, and its output is currently cut off, so it is not supporting the vehicle. Press “Restore capacitor output” to reconnect it, and have the capacitor inspected by your dealer.';

  @override
  String get capacitorSelfCheckDialogTitle => 'Start capacitor self-check';

  @override
  String get capacitorSelfCheckDialogBody =>
      'This puts the capacitor into its self-check mode. It is a command sent to the unit, not a screen refresh.\n\nWhile the check runs the capacitor\'s voltage drops noticeably, and the app cannot tell you in advance how long that lasts — units have been seen finishing in a few seconds and have been seen staying in this mode indefinitely.\n\nIf the check does not pass, the app puts the capacitor back to normal output and tells you the result.\n\nDo not do this while the vehicle is depending on this unit to start.';

  @override
  String get capacitorSelfCheckDialogConfirm => 'I understand — start it';

  @override
  String get capacitorSelfCheckNotReady =>
      'This unit has not sent the details needed to authorise the command yet. Please wait a moment and try again.';

  @override
  String get capacitorSelfCheckDoneSnack =>
      'Self-check finished — the unit reports normal again.';

  @override
  String get capacitorSelfCheckFailedResultSnack =>
      'The self-check did not pass, and the capacitor has not returned to normal output. You can press “Restore capacitor output” to try again; if it never comes back, the unit may have locked itself after repeated failed checks — the app cannot undo that. Have it inspected by your dealer.';

  @override
  String get capacitorSelfCheckFailedRestoredSnack =>
      'The self-check did not pass — capacitor output has been restored. Do not keep re-checking: after several failed checks in a row the unit may lock itself, and the app cannot undo that. Have this capacitor inspected by your dealer.';

  @override
  String get capacitorSelfCheckRepeatDialogTitle =>
      'This capacitor failed its last check';

  @override
  String get capacitorSelfCheckRepeatDialogBody =>
      'The last self-check on this capacitor did not pass.\n\nAfter several failed checks in a row the unit may lock itself: its output stays cut and the app cannot undo that.\n\nUnless the cause has been dealt with, checking again is not recommended — have it inspected by your dealer first.';

  @override
  String get capacitorSelfCheckRepeatDialogConfirm => 'Check again anyway';

  @override
  String capacitorSelfCheckLastPassed(String date) {
    return 'Last check: $date, passed';
  }

  @override
  String capacitorSelfCheckLastFailed(String date) {
    return 'Last check: $date, did not pass';
  }

  @override
  String capacitorSelfCheckLastFailedStreak(String date, int count) {
    return 'Last check: $date, did not pass ($count times in a row)';
  }

  @override
  String get capacitorSelfCheckLastSource => 'As recorded on this phone';

  @override
  String get controlRestoreCapacitorOutput => 'Restore capacitor output';

  @override
  String get capacitorRestoreDialogTitle => 'Restore capacitor output';

  @override
  String get capacitorRestoreDialogBody =>
      'This capacitor reports that its self-check did not pass, and its output is currently cut off, so it is not supporting the vehicle.\n\nRestoring reconnects it to the vehicle. A failed check can mean the capacitor has lost capacity; have it inspected by your dealer.';

  @override
  String get capacitorRestoreDialogConfirm => 'Restore output';

  @override
  String get capacitorRestoreDoneSnack => 'Capacitor output restored.';

  @override
  String get capacitorRestoreNoResponseSnack =>
      'The command was sent, but the capacitor did not return to normal mode.';

  @override
  String get capacitorSelfCheckStillRunningSnack =>
      'The unit has not reported normal yet. It may still be in self-check; the app has not sent anything to take it out of that mode. Keep watching the status above.';

  @override
  String get capacitorSelfCheckFlagNotBackSnack =>
      'The unit reports normal mode again, but one of its other status flags has not gone back to the value it had before the check started. That usually clears within a few seconds. Wait for it to come back before relying on this unit — the app has not sent anything to change it.';

  @override
  String get capacitorSelfCheckNoResponseSnack =>
      'The command was sent, but the unit did not enter self-check, so nothing has changed. A unit may refuse while the engine runs, while charging or while its voltage is settling; turn the engine off, wait about a minute and try again.';

  @override
  String capacitorSelfCheckFailedSnack(String error) {
    return 'Could not send the self-check command: $error';
  }

  @override
  String get releaseSentNoAuthSnack =>
      'Release command sent (experimental: no auth)';

  @override
  String get releaseSentSnack => 'Release cut-off command sent';

  @override
  String releaseFailedSnack(String error) {
    return 'Release failed: $error';
  }

  @override
  String get commonCutOffAction => 'Cut Off';

  @override
  String modeSentSnack(String action, String status) {
    return '$action command sent. The device currently reports: $status. This model sends no acknowledgement — watch the actual state.';
  }

  @override
  String modeSentNoAuthSnack(String action, String status) {
    return '$action command sent without auth (experimental). The device currently reports: $status.';
  }

  @override
  String modeChangedSnack(String action, String status) {
    return '$action done — the device now reports: $status.';
  }

  @override
  String modeUnchangedSnack(String action, String status) {
    return '$action command sent, but the device state did not change (still: $status).';
  }

  @override
  String modeUnchangedNoAuthSnack(String action, String status) {
    return '$action sent without auth (experimental); the device state did not change (still: $status).';
  }

  @override
  String modeLinkLostSnack(String action) {
    return 'Couldn\'t confirm $action — the Bluetooth link dropped while waiting for the device to report. Reconnect and check the device status.';
  }

  @override
  String modeTargetChangedSnack(String action) {
    return '$action stopped — the connection changed while it was running, so nothing more was sent. Check the device\'s status before trying again.';
  }

  @override
  String modeGateChangedSnack(String action) {
    return '$action was not sent: the device\'s state changed while you were confirming.';
  }

  @override
  String modeUnchangedRetriedSnack(String action, int count, String status) {
    return '$action sent $count×, but the device still reports: $status. It can take a few tries or a reconnect — please try again shortly.';
  }

  @override
  String get cutOffDialogTitle => 'Send Cut-off Command';

  @override
  String get cutOffDialogBody =>
      'Cutting off stops the output. The vehicle will not start until you press Restore Power.\n\nRestoring is not guaranteed; if it fails, this app cannot bring power back. Make sure you have another way to restore power (the vendor tool, or your dealer). You take this risk yourself.\n\nBefore sending, switch the engine off, turn the power off, and make sure nobody is in the vehicle.';

  @override
  String get cutOffDialogConfirm => 'I understand — send it';

  @override
  String cutOffFailedSnack(String error) {
    return 'Cut-off command failed: $error';
  }

  @override
  String get cutOffDisabledNote =>
      'The cut-off command can only be sent while the device reports it is running normally.';

  @override
  String get cutOffLinkLostSnack =>
      'Couldn\'t confirm the cut-off — Bluetooth dropped while waiting for the device to report. The unit may already be cut off, and it stays that way across a disconnect. Reconnect; if it shows cut off, press Restore Power.';

  @override
  String get cutOffGenerationNote =>
      'Cut-off is only offered on batteries whose serial starts with 0168 or 0169.';

  @override
  String get commonLockAction => 'Lock';

  @override
  String get lockDialogTitle => 'Send Lock Command';

  @override
  String get lockDialogBody =>
      'Locking (anti-theft) stops the output. The vehicle will not start until you press Restore Power.\n\nRestoring is not guaranteed; if it fails, this app cannot bring power back. Make sure you have another way to restore power (the vendor tool, or your dealer). You take this risk yourself.\n\nBefore sending, switch the engine off, turn the power off, and make sure nobody is in the vehicle.';

  @override
  String get lockDialogConfirm => 'I understand — lock it';

  @override
  String lockFailedSnack(String error) {
    return 'Lock command failed: $error';
  }

  @override
  String get lockLinkLostSnack =>
      'Couldn\'t confirm the lock — Bluetooth dropped while waiting for the device to report. The unit may already be locked, and it stays that way across a disconnect. Reconnect; if it shows anti-theft, press Restore Power.';

  @override
  String get lockDisabledNote =>
      'The lock command can only be sent while the device reports it is running normally.';

  @override
  String get lockGenerationNote =>
      'Lock is only offered on batteries whose serial starts with 0168 or 0169.';

  @override
  String get cutOffLockDisabledNote =>
      'Cut-off and lock can only be sent while the device reports it is running normally.';

  @override
  String get cutOffLockGenerationNote =>
      'Cut-off and lock are only offered on batteries whose serial starts with 0168 or 0169.';

  @override
  String get releaseDisabledNote =>
      'The device reports it is running normally — not in cut-off or anti-theft mode, so there is nothing to restore.';

  @override
  String get lowVoltageProtectionActive => 'Low-voltage protection';

  @override
  String get antiTheftDialogTitle => 'Enable Anti-theft Mode';

  @override
  String get antiTheftDialogBody =>
      'Anti-theft mode is not fully verified and appears only on supported models. Are you sure you want to send the anti-theft command?';

  @override
  String get antiTheftSentSnack => 'Anti-theft command sent';

  @override
  String antiTheftFailedSnack(String error) {
    return 'Command failed: $error';
  }

  @override
  String get releaseConfirmTitle => 'Restore normal operation';

  @override
  String get releaseConfirmBody =>
      'Use this if your battery is in anti-theft or cut-off mode — it asks the pack to return to normal.\n\nThis is still an experimental function. Please use it with care.';

  @override
  String get releaseConfirmContinue => 'Restore';

  @override
  String get releaseDialogErrorAuthFormat =>
      'Invalid auth value format (use decimal or 0x hexadecimal)';

  @override
  String get releaseDialogErrorDealerLength =>
      'Dealer code must be at least 8 digits';

  @override
  String get releaseDialogBody =>
      'Sends the \"release cut-off\" command. Use the cut-off password, or enter your auth values directly.';

  @override
  String get modeAuthDialogBody =>
      'Use the cut-off password, or enter your auth values directly.';

  @override
  String get releaseDialogAuthModePassword => 'Password';

  @override
  String get releaseDialogAuthModeCode => 'Advanced: My Code';

  @override
  String get releaseDialogDealerCodeHint =>
      'Dealer code (auto-filled when connected)';

  @override
  String get releaseDialogPasswordHint => 'Cut-off password';

  @override
  String get releaseDialogCbHint => 'cb (dealer code value, e.g. 168 or 0xA8)';

  @override
  String get releaseDialogPwSumHint =>
      'pwSum (password checksum, e.g. 204 or 0xCC)';

  @override
  String get releaseDialogWarnBox =>
      'After releasing, do not re-lock; the device\'s own over-voltage / under-voltage / over-temperature protection stays active.';

  @override
  String get releaseDialogConfirm => 'Confirm Release';

  @override
  String get devicesConnectFailed => 'Connection failed, please try again';

  @override
  String get devicesConnectFailedBluetoothOff =>
      'Bluetooth is off — turn it on and try again';

  @override
  String get devicesConnectFailedBluetoothUnauthorized =>
      'This app is not allowed to use Bluetooth. Enable it in Settings';

  @override
  String get devicesConnectFailedPermission =>
      'Bluetooth permission is missing. Grant it in Settings';

  @override
  String get devicesConnectFailedStale =>
      'This unit could not be found — scan again, then reconnect';

  @override
  String get devicesConnectFailedUnreachable =>
      'This device could not be found. Check it is nearby and switched on';

  @override
  String get devicesConnectFailedWrongDevice =>
      'That is a different unit — its address does not match the one you saved. Disconnected';

  @override
  String get devicesRemoveTitle => 'Remove device';

  @override
  String devicesRemoveBody(String alias) {
    return 'Remove \"$alias\" from your saved list? (The device itself is unaffected.)';
  }

  @override
  String get devicesRemove => 'Remove';

  @override
  String get devicesSavedSection => 'Saved devices';

  @override
  String devicesSavedCount(int count) {
    return 'Saved · $count';
  }

  @override
  String get deviceBadgeConnected => 'Connected';

  @override
  String get deviceBadgeConnecting => 'Connecting';

  @override
  String get deviceBadgeOffline => 'Not connected';

  @override
  String get deviceBadgeFailed => 'Connection failed';

  @override
  String get deviceBadgeNotAnswering => 'Not answering';

  @override
  String get homeAddFirstDevice => 'Add your first device';

  @override
  String homeUnsavedConnected(String name) {
    return 'Connected: $name (not saved)';
  }

  @override
  String get homeUnsavedConnectedSub =>
      'Once saved, it will appear on the home page.';

  @override
  String get homeUnsavedView => 'View';

  @override
  String get homeDemoNotOnHome =>
      'The demo device doesn\'t stay on the home page';

  @override
  String get homeDemoOpenDashboard => 'View demo dashboard';

  @override
  String get homeModuleSpeed => 'Speed';

  @override
  String get homeEditTitle => 'Edit home';

  @override
  String get homeEditAddCard => 'Add card';

  @override
  String get homeEditRestoreDefaults => 'Restore default layout';

  @override
  String get homeEditTidy => 'Tidy up';

  @override
  String get homeEditTidyConfirmTitle => 'Tidy up the layout?';

  @override
  String homeEditTidyConfirmBody(int sizes, int columns) {
    return 'This hands the size of $sizes cards and the column of $columns cards you set back to automatic. You can undo it right after.';
  }

  @override
  String get homeEditTidyDone => 'Layout tidied';

  @override
  String get homeEditUndo => 'Undo';

  @override
  String get homeTileSizeAuto => 'Auto';

  @override
  String get homeTileSizeUser => 'Set by you';

  @override
  String get homeTileResetAuto => 'Back to automatic';

  @override
  String get homeModuleClock => 'Clock';

  @override
  String get homeStyleTitle => 'Card appearance';

  @override
  String get homeStyleShellSection => 'Frame';

  @override
  String get homeStyleViewSection => 'Content';

  @override
  String get homeStyleApplyShellToAll => 'Apply frame to every card';

  @override
  String get cardShellStandard => 'Standard';

  @override
  String get cardShellMinimal => 'Minimal';

  @override
  String get cardShellDense => 'Compact';

  @override
  String get cardViewReadoutsGrid => 'Grid';

  @override
  String get cardViewReadoutsBig => 'Big number';

  @override
  String get cardViewGaugeDial => 'Dial';

  @override
  String get cardViewGaugeNumeric => 'Numbers';

  @override
  String get cardViewClockDigital => 'Digital';

  @override
  String get homeEditTutorialTitle => 'How editing works';

  @override
  String get homeEditTutorialDragLead =>
      'Only the handle at the top-left drags';

  @override
  String get homeEditTutorialDragBody =>
      'Hold the six-dot handle at a card\'s top-left to move it. Pressing the card itself does nothing — that is left for scrolling the page. Hold the card near the top or bottom edge and the list scrolls along with you.';

  @override
  String get homeEditTutorialDropLead =>
      'Where you let go decides what happens';

  @override
  String get homeEditTutorialDropBody =>
      'Drop on another card and the two swap places, each keeping its own width. Drop on the thin line between two rows and the card takes a row of its own. Drop into a dashed gap and it pairs with that gap\'s neighbour, becoming half width by itself.';

  @override
  String get homeEditTutorialShapeLead =>
      'The shape button switches full and half width';

  @override
  String get homeEditTutorialShapeBody =>
      'The frame button at a card\'s top-right switches it between full width and half width. A card that becomes half width gets a dashed gap beside it, waiting for a second card.';

  @override
  String get homeEditTutorialManageLead => 'Remove, add, and it saves itself';

  @override
  String get homeEditTutorialManageBody =>
      'The cross removes a card. When one card is left it turns grey, because the home page cannot be empty. \"Add card\" below lists the cards your device actually has, and \"Restore default layout\" goes back to the arrangement the app works out by itself. There is no save button — every change is already saved.';

  @override
  String get homeEditTutorialDontShowAgain => 'Don\'t show this again';

  @override
  String get homeEditTutorialGotIt => 'Got it';

  @override
  String get devicesNoSaved => 'No saved devices yet';

  @override
  String get devicesUnnamed => 'Unnamed device';

  @override
  String get devicesScanning => 'Scanning…';

  @override
  String get devicesScanNotStarted =>
      'The scan did not start. Tap Rescan to try again.';

  @override
  String get devicesNearbyNotFound =>
      'No nearby devices found (make sure the device is powered on, Bluetooth is enabled, and you are close by)';

  @override
  String devicesNearbyNoneVendor(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count Bluetooth devices are nearby, but none of them looks like an RCE device. If yours is missing, tap Show all above.',
      one:
          '1 Bluetooth device is nearby, but none of them looks like an RCE device. If yours is missing, tap Show all above.',
    );
    return '$_temp0';
  }

  @override
  String get devicesUnknownName => 'Unknown';

  @override
  String get devicesShowRceOnly => 'Show RCE devices only';

  @override
  String devicesShowAllWithHidden(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Show all BLE devices ($count non-RCE hidden)',
      one: 'Show all BLE devices (1 non-RCE hidden)',
    );
    return '$_temp0';
  }

  @override
  String get devicesShowAll => 'Show all BLE devices';

  @override
  String devicesHiddenWeak(int count, String dbm) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count devices weaker than $dbm dBm hidden (Settings → Search signal threshold)',
      one:
          '1 device weaker than $dbm dBm hidden (Settings → Search signal threshold)',
    );
    return '$_temp0';
  }

  @override
  String devicesNearbyAllWeak(int count, String dbm) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count devices are nearby, but every signal is weaker than $dbm dBm. Move closer, or relax Settings → Search signal threshold.',
      one:
          '1 device is nearby, but its signal is weaker than $dbm dBm. Move closer, or relax Settings → Search signal threshold.',
    );
    return '$_temp0';
  }

  @override
  String devicesMetaLastSeen(String time) {
    return 'Last $time';
  }

  @override
  String get devicesSheetTitle => 'Select device';

  @override
  String get devicesRescan => 'Rescan';

  @override
  String get devicesNearbyScanning => 'Scanning nearby…';

  @override
  String get devicesNearby => 'Nearby';

  @override
  String get devicesDisconnect => 'Disconnect';

  @override
  String get devicesConnect => 'Connect';

  @override
  String get devicesAdapterOff =>
      'Bluetooth is off. Turn on Bluetooth before scanning.';

  @override
  String get devicesAliasSuggestion1 => 'Capacitor #1 (front car)';

  @override
  String get devicesAliasSuggestion2 => 'Capacitor #2 (backup)';

  @override
  String get devicesAliasSuggestion3 => 'Motorcycle capacitor';

  @override
  String get devicesAliasRenameTitle => 'Rename';

  @override
  String get devicesAliasSaveTitle => 'Save device';

  @override
  String get devicesAliasRenameBody => 'Set a new alias for this device.';

  @override
  String get devicesAliasSaveBody =>
      'Connected successfully. Give this device a memorable alias so you can quickly reconnect from \"Saved devices\" next time.';

  @override
  String get devicesAliasSave => 'Save';

  @override
  String get devicesAliasSaveAlias => 'Save alias';

  @override
  String get devicesAliasSkip => 'Skip';

  @override
  String get devicesAliasHint => 'e.g. Capacitor #1 (front car)';

  @override
  String get historyFilterAll => 'All';

  @override
  String get historyFilterToday => 'Today';

  @override
  String get historyScopeAllDevices => 'All devices';

  @override
  String historyScopeHiddenNote(int count) {
    return '$count more record(s) are not shown: they were saved before the app had identified which unit they came from.';
  }

  @override
  String get historyFilterWarning => 'Warnings';

  @override
  String get historyExportCsv => 'Export CSV';

  @override
  String historyExportSubject(String appName) {
    return '$appName History';
  }

  @override
  String get historyChartTodayTitle => 'Today\'s Voltage Trend';

  @override
  String get historyChartTitle => 'Voltage Trend';

  @override
  String get historyChartCurrentTitle => 'Current Trend';

  @override
  String get historyChartTodayCurrentTitle => 'Today\'s Current Trend';

  @override
  String get historyChartBothTitle => 'Voltage / Current Trend';

  @override
  String get historyChartTodayBothTitle => 'Today\'s Voltage / Current Trend';

  @override
  String get historyChartSeriesBothName => 'V + A';

  @override
  String get historyRangeToday => 'Today';

  @override
  String get historyRangeWeek => '7d';

  @override
  String get historyRangeAll => 'All';

  @override
  String get historyRangeCustom => 'Custom';

  @override
  String get historyCustomRangeTitle => 'Select time range';

  @override
  String get historyCustomRangeFrom => 'From';

  @override
  String get historyCustomRangeTo => 'To';

  @override
  String get historyCustomRangeApply => 'Apply';

  @override
  String historyCustomRangeLabel(String from, String to) {
    return '$from – $to';
  }

  @override
  String get historyCustomRangeNoData => 'No records for this unit yet';

  @override
  String get deviceHistoryMore => 'More';

  @override
  String get historyLegendVoltage => 'Voltage';

  @override
  String get historyLegendCurrent => 'Current';

  @override
  String get historyChartSeriesToggle => 'Switch between voltage and current';

  @override
  String get historyChartSeriesSwitchLabel => 'Switch';

  @override
  String get historyChartAllDevicesNoCurrentNote =>
      'Current is not shown for “All devices”: battery and power-bank units sign current the opposite way round, so averaging them together would cancel the direction out. Pick one device to see its current.';

  @override
  String get historyLegendTemperature => 'Temperature';

  @override
  String get historyLegendRange => 'Range (min–max)';

  @override
  String get historyStatMin => 'MIN';

  @override
  String get historyStatAvg => 'AVG';

  @override
  String get historyStatMax => 'MAX';

  @override
  String historyDetailSamples(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count samples',
      one: '1 sample',
    );
    return '$_temp0';
  }

  @override
  String historyLoadFailed(String error) {
    return 'Failed to load history: $error';
  }

  @override
  String get historyEmptyToday =>
      'No records today.\nThey start accumulating once a device is connected.';

  @override
  String historyEmptyWarning(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'No warnings or events in the most recent $count records.',
      one: 'No warnings or events in the most recent record.',
      zero: 'No records loaded, so there are no warnings to show.',
    );
    return '$_temp0';
  }

  @override
  String get historyEmptyAll =>
      'No history yet.\nIt starts accumulating once a device is connected.';

  @override
  String get historyEmptyNoDevices =>
      'No device records yet.\nThey start accumulating once you connect a device and give it a name.';

  @override
  String get historyEmptyDeviceRange =>
      'No records for this device in the selected range.';

  @override
  String get deviceDetailTabLive => 'Live';

  @override
  String get deviceDetailTabHistory => 'History';

  @override
  String get deviceHistorySectionTitle => 'This device\'s records';

  @override
  String get deviceHistoryEmpty =>
      'No records for this device yet.\nThey start accumulating once it is connected.';

  @override
  String deviceHistoryEmptyWarningOffline(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'No warnings or events in the most recent $count records. Not connected, so only the status the device itself reported could be judged.',
      zero: 'No records loaded, so there are no warnings to show.',
    );
    return '$_temp0';
  }

  @override
  String get deviceHistoryLoading => 'Reading this device\'s records…';

  @override
  String deviceHistoryShowMore(int count) {
    return 'Show $count more';
  }

  @override
  String get deviceHistoryRefresh => 'Refresh';

  @override
  String get historyListMinuteNote =>
      'The list shows one row per minute. Tap a row to see the seconds inside it.';

  @override
  String historySecondsSheetTitle(String time) {
    return 'Seconds in $time';
  }

  @override
  String historySecondsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count seconds recorded',
      one: '1 second recorded',
    );
    return '$_temp0';
  }

  @override
  String historySecondsSamples(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count telemetry snapshots',
      one: '1 telemetry snapshot',
    );
    return '$_temp0';
  }

  @override
  String get historySecondsLegacyOnly =>
      'This minute was recorded before the app stored per-second data, so only the minute average exists. Nothing was lost — there simply are no per-second readings for it.';

  @override
  String get historySecondsLegacyRow =>
      'Minute average — recorded before per-second storage';

  @override
  String get historySecondsInProgress => 'This minute is still being recorded.';

  @override
  String get historySecondsEmpty => 'No readings stored for this minute.';

  @override
  String get historyChartExpand => 'Full screen';

  @override
  String historyChartGapMinutes(num count) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.compact(
      locale: localeName,
    );
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Not connected for $countString minutes',
      one: 'Not connected for 1 minute',
    );
    return '$_temp0';
  }

  @override
  String historyChartGapHours(num count) {
    final intl.NumberFormat countNumberFormat = intl.NumberFormat.compact(
      locale: localeName,
    );
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Not connected for $countString hours',
      one: 'Not connected for 1 hour',
    );
    return '$_temp0';
  }

  @override
  String historyChartBucketMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Each point on the chart averages $count minutes',
      one: 'Each point on the chart averages 1 minute',
    );
    return '$_temp0';
  }

  @override
  String historyChartBucketHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Each point on the chart averages $count hours',
      one: 'Each point on the chart averages 1 hour',
    );
    return '$_temp0';
  }

  @override
  String historyChartBucketShortMinutes(int count) {
    return '$count min / point';
  }

  @override
  String historyChartBucketShortHours(int count) {
    return '$count h / point';
  }

  @override
  String historyFooter(int count) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString records · Local SQLite · Export CSV / Share',
      one: '1 record · Local SQLite · Export CSV / Share',
    );
    return '$_temp0';
  }

  @override
  String get historyRowEventCutOff => 'Cut-off mode activated';

  @override
  String get historyRowEventAntiTheft => 'Anti-theft mode activated';

  @override
  String get historyRowEventCutOffAndAntiTheft =>
      'Cut-off and anti-theft both activated in this minute';

  @override
  String historyRowSoh(int percent) {
    return 'SOH $percent%';
  }

  @override
  String historyRowCurrent(String amps) {
    return 'Current ${amps}A';
  }

  @override
  String historyRowCurrentDirected(String amps, String direction) {
    return 'Current ${amps}A $direction';
  }

  @override
  String get historyRowThresholdWarning => 'Warning threshold';

  @override
  String get historyStatusEvent => 'Event';

  @override
  String get historyChartInsufficientData => 'Too short a span to chart yet';

  @override
  String get settingsConnectionHeading => 'Connection';

  @override
  String get settingsInfoButtonLabel => 'More info';

  @override
  String get settingsAutoReconnectLabel => 'Auto-connect';

  @override
  String get settingsAutoReconnectInfo =>
      'Whether it connects when the app starts is set by “Multi-device connection management” below. Simple mode is the exception: it connects the last-used device.';

  @override
  String get settingsAutoReconnectSub =>
      'Reconnects after a drop and connects when you open a device. Off: only what you tap.';

  @override
  String get settingsBackgroundMonitorLabel =>
      'Keep monitoring in the background';

  @override
  String get settingsBackgroundMonitorInfoAndroid =>
      'A notification stays up while connected. If readings still stop, exclude this app from battery optimisation in system settings.';

  @override
  String get settingsBackgroundMonitorSubAndroid =>
      'Keeps recording with the screen off or in another app.';

  @override
  String get settingsBackgroundMonitorInfoIos =>
      'iOS scheduling and Low Power Mode decide, so the link may drop; time without it is not recorded.';

  @override
  String get settingsBackgroundMonitorSubIos =>
      'Records in the background as long as the connection can be maintained; uses more battery.';

  @override
  String get settingsKeepAwakeLabel => 'Keep screen awake while connected';

  @override
  String get settingsKeepAwakeSub =>
      'Screen won\'t turn off automatically, handy for viewing while riding (active when connected)';

  @override
  String get settingsScanRssiLabel => 'Search signal threshold';

  @override
  String get settingsScanRssiInfo =>
      'Only the Search list is affected; saved devices and auto-connect are not. Closer to 0 means a stronger signal.';

  @override
  String get settingsScanRssiSub =>
      'Devices weaker than this stay out of the Search list.';

  @override
  String get settingsScanRssiOff => 'Any';

  @override
  String settingsScanRssiValue(String dbm) {
    return '$dbm dBm';
  }

  @override
  String monitorNotificationTitle(String appName) {
    return '$appName · monitoring';
  }

  @override
  String monitorNotificationTitleConnecting(String appName) {
    return '$appName · connecting…';
  }

  @override
  String monitorNotificationTitleStalled(String appName) {
    return '$appName · no data';
  }

  @override
  String get monitorNotificationStop => 'Stop';

  @override
  String get monitorChannelName => 'Background monitoring';

  @override
  String get monitorChannelDescription =>
      'Ongoing notification showing live voltage and charge while connected';

  @override
  String get settingsDisplayHeading => 'Display';

  @override
  String get settingsAppModeLabel => 'Mode';

  @override
  String get settingsAppModeSub =>
      'Simple mode has no Home; speed and the G meter are off.';

  @override
  String get settingsAppModePersonal => 'Personal';

  @override
  String get settingsAppModeAdvanced => 'Simple';

  @override
  String get settingsDisabledByAdvancedMode =>
      'Simple mode has turned this off. Switch back to Personal to restore your setting.';

  @override
  String get settingsThemeLabel => 'Theme';

  @override
  String get settingsThemeSub => 'Interface colors (Auto: follow system)';

  @override
  String get settingsThemeLight => 'Light';

  @override
  String get settingsThemeDark => 'Dark';

  @override
  String get settingsThemeAuto => 'Auto';

  @override
  String get settingsTextSizeLabel => 'Text size';

  @override
  String get settingsTextSizeSub =>
      'Large: a bit bigger than your system font · Small: same as system';

  @override
  String get settingsTextSizeLarge => 'Large';

  @override
  String get settingsTextSizeSmall => 'Small';

  @override
  String get settingsAllowLandscapeLabel => 'Allow landscape';

  @override
  String get settingsAllowLandscapeInfo =>
      'Tablets and most large car screens can always turn.';

  @override
  String get settingsAllowLandscapeSub =>
      'Lets a phone or a small car screen turn sideways.';

  @override
  String get settingsAccentThemeLabel => 'Accent colour';

  @override
  String get settingsAccentThemeSub =>
      'Two colours, not one — the second is what charts draw temperature with';

  @override
  String get accentThemeAmber => 'Amber';

  @override
  String get accentThemeAzure => 'Azure';

  @override
  String get accentThemeViolet => 'Violet';

  @override
  String get accentThemeMagenta => 'Magenta';

  @override
  String get accentThemeLime => 'Lime';

  @override
  String get accentThemeTeal => 'Teal';

  @override
  String get settingsSpeedDetectionLabel => 'Speed detection';

  @override
  String get settingsSpeedDetectionSub =>
      'Add a GPS speed card to the home page. Off by default.';

  @override
  String get settingsSpeedUnitLabel => 'Speed unit';

  @override
  String get speedConsentTitle => 'Turn on speed detection?';

  @override
  String get speedConsentIntro =>
      'This feature uses your phone\'s location. Before turning it on, please note all four of these:';

  @override
  String get speedConsentPointForeground =>
      'GPS is used only on the dashboard while the app is in the foreground; it stops when the app is backgrounded.';

  @override
  String get speedConsentPointRecorded =>
      'Speed recorded while connected is written to history and is included in the diagnostic files you export.';

  @override
  String get speedConsentPointNoLocationStored =>
      'Location coordinates are never stored and never appear in any export.';

  @override
  String get speedConsentPointBattery => 'It increases battery use.';

  @override
  String get speedConsentEnable => 'Enable';

  @override
  String get speedCardWaitingTitle => 'Waiting for a fix';

  @override
  String get speedCardWaitingBody =>
      'Acquiring the first GPS reading. This can take a few seconds after starting, or indoors.';

  @override
  String get speedCardPermissionDeniedTitle => 'No location permission';

  @override
  String get speedCardPermissionDeniedBody =>
      'The system has not granted this app location access, so speed cannot be shown.';

  @override
  String get speedCardPermissionPermanentBody =>
      'Location permission was permanently denied, so the system will not ask again. Grant \"While Using the App\" access in system settings.';

  @override
  String get speedCardOpenSystemSettings => 'Open system settings';

  @override
  String get speedCardHeld => 'Held';

  @override
  String get speedCardNoSignal => 'No signal';

  @override
  String speedCardAccuracy(String value, String unit) {
    return '±$value $unit';
  }

  @override
  String speedCardLastMeasured(String value, String unit, int seconds) {
    return 'Last measured $value $unit, $seconds s ago';
  }

  @override
  String get speedCardAccelLabel => 'Accel';

  @override
  String get speedQualityGood => 'Good';

  @override
  String get speedQualityFair => 'Fair';

  @override
  String get speedQualityPoor => 'Poor';

  @override
  String get speedQualityNone => 'No signal';

  @override
  String get gForceCardHeading => 'G meter';

  @override
  String get gForceLongLabel => 'Long';

  @override
  String get gForceLatLabel => 'Lat';

  @override
  String get gForcePeakLabel => 'Peak';

  @override
  String get gForceAccel => 'accel';

  @override
  String get gForceBrake => 'brake';

  @override
  String get gForceLeft => 'left';

  @override
  String get gForceRight => 'right';

  @override
  String get gForceResetPeakHint => 'Tap the peak to reset';

  @override
  String get settingsGMeterLabel => 'G meter';

  @override
  String get settingsGMeterSub =>
      'Adds a G card to Home; needs a calibration. Off by default.';

  @override
  String get settingsGCalibrationLabel => 'Calibrate mount';

  @override
  String get settingsGCalibrationNever =>
      'Not calibrated yet - the card will not appear';

  @override
  String get settingsGCalibrationInvalid =>
      'Calibration is no longer valid - the mount seems to have moved';

  @override
  String settingsGCalibrationDone(String when) {
    return 'Last calibrated $when';
  }

  @override
  String get settingsGCalibrationClear => 'Clear calibration';

  @override
  String get settingsGCalibrationCleared => 'Calibration cleared.';

  @override
  String get gConsentTitle => 'Turn on the G meter?';

  @override
  String get gConsentRecorded =>
      'Longitudinal and lateral G are written into recorded history and travel inside every diagnostic export.';

  @override
  String get gConsentCalibration =>
      'The feature stays inactive until you calibrate the phone against the frame. The calibration starts right after this.';

  @override
  String get gConsentEnable => 'Enable';

  @override
  String get gConsentCancel => 'Cancel';

  @override
  String get gWizardTitle => 'Calibrate G meter';

  @override
  String get gWizardMountTitle => 'Mount the phone first';

  @override
  String get gWizardMountBody =>
      'Fix the phone to the frame the way you ride with it. The calibration describes THAT position - moving the phone afterwards means doing this again.';

  @override
  String get gWizardStart => 'Start';

  @override
  String get gWizardStillTitle => 'Hold still';

  @override
  String get gWizardStillBody =>
      'Stand the bike upright — centre stand or level ground, not the side stand — then keep still. Measuring which way is up.';

  @override
  String get gWizardMovedTitle => 'It moved';

  @override
  String get gWizardMovedBody =>
      'Something moved while measuring, so the reading would not have been gravity alone. Try again.';

  @override
  String get gWizardRetry => 'Try again';

  @override
  String get gWizardLaunchTitle => 'Now pull away in a straight line';

  @override
  String get gWizardLaunchBody =>
      'Ride off gently and straight ahead for a couple of seconds. That is how the app learns which way is forward - a launch taken while turning will point it the wrong way.';

  @override
  String get gWizardDoneTitle => 'Calibrated';

  @override
  String get gWizardDoneBody =>
      'Check it: accelerating should push the dot straight up, braking straight down. If it leans, calibrate again.';

  @override
  String get gWizardSave => 'Save';

  @override
  String get gWizardRecalibrate => 'Calibrate again';

  @override
  String get settingsTempUnitLabel => 'Temperature unit';

  @override
  String get settingsLanguageLabel => 'Language';

  @override
  String get settingsLanguageSub =>
      'Interface language (System: follow device)';

  @override
  String get settingsLanguageZhHant => '繁體中文';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsLanguageSystem => 'System';

  @override
  String get settingsDataHeading => 'Data';

  @override
  String get settingsRetentionLabel => 'Keep history for';

  @override
  String get settingsRetentionInfo =>
      'Recording while connected never stops; this only sets how long records are kept.';

  @override
  String get settingsRetentionSub =>
      'How long old records stay. Shortening deletes at once, with no undo.';

  @override
  String get retention30Days => '30 days';

  @override
  String get retention90Days => '90 days';

  @override
  String get retention365Days => '1 year';

  @override
  String get retentionForever => 'Forever';

  @override
  String get settingsRetentionShrinkTitle => 'Shorten history retention?';

  @override
  String settingsRetentionShrinkBody(String period, int count, String cutoff) {
    final intl.NumberFormat countNumberFormat =
        intl.NumberFormat.decimalPattern(localeName);
    final String countString = countNumberFormat.format(count);

    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$countString records',
      one: '1 record',
    );
    return 'Switching to \"$period\" deletes $_temp0 from before $cutoff right away. This cannot be undone.';
  }

  @override
  String get settingsRetentionShrinkConfirm => 'Delete';

  @override
  String get settingsHistorySizeLabel => 'History storage used';

  @override
  String settingsHistorySizeSub(String used, String perYear) {
    return 'Currently $used; about $perYear more a year.';
  }

  @override
  String settingsHistorySizeSubShort(String used) {
    return 'Currently $used. The retention setting above controls this.';
  }

  @override
  String get settingsExportAllLabel => 'Export all data (CSV)';

  @override
  String get settingsClearHistoryLabel => 'Clear history';

  @override
  String settingsExportSubjectAllData(String appName) {
    return '$appName all data';
  }

  @override
  String get settingsClearHistoryTitle => 'Clear history';

  @override
  String get settingsClearHistoryBody =>
      'This will delete all telemetry history on this device. This action cannot be undone.';

  @override
  String get settingsClearConfirm => 'Clear';

  @override
  String get settingsHistoryCleared => 'History cleared';

  @override
  String get settingsDiagnosticsHeading => 'Diagnostics / Developer';

  @override
  String get rawLogOffDialogTitle => 'This log will have no packet contents';

  @override
  String get rawLogOffDialogBody =>
      '\"Log raw Bluetooth packets\" is currently off, so this file will contain only connection events — none of the data the device actually sent. If you are reporting a problem to the developers, it will not help much.\n\nAfter enabling it you need to reconnect and use the device once before anything is recorded.';

  @override
  String get rawLogOffExportAnyway => 'Export anyway';

  @override
  String get rawLogOffEnable => 'Turn it on';

  @override
  String get rawLogEnabledSnack =>
      'Raw packet logging is on. Reconnect, use the device for a while, then export again.';

  @override
  String get rawLogContentsDialogTitle =>
      'This log contains your device\'s Bluetooth address';

  @override
  String get rawLogContentsDialogBody =>
      'Raw packet logging is on, so this file includes the frames the device sent — and one of them is the device reporting its own Bluetooth hardware address.\n\nThis is your own hardware, not personal data, and the device already broadcasts it to anything in range. It is kept in the file on purpose: removing it would break the frame checksums that make a capture usable as evidence.\n\nJust be aware of it before posting the file somewhere public.';

  @override
  String get rawLogContentsContinue => 'Got it, export';

  @override
  String get exportIdentifiersNote =>
      'The export also contains: the names and notes you gave your devices, product serial numbers, and the names of nearby Bluetooth devices seen while scanning (including other people\'s).';

  @override
  String get settingsRawPacketLogLabel => 'Log raw Bluetooth packets';

  @override
  String get settingsRawPacketLogInfo =>
      'Raw sent and received data, for bug reports or decoding unknown commands. On by default.';

  @override
  String get settingsRawPacketLogSub =>
      'Logs raw packets for bug reports; includes the device\'s Bluetooth address.';

  @override
  String get settingsShowMarkBarLabel => 'Show the marking bar';

  @override
  String get settingsShowMarkBarSub =>
      'Shows “Mark what you are doing” at the bottom of the device page';

  @override
  String get settingsShowMarkBarInfo =>
      'For helping to decode a device: tap a mark on the device page to tell the app what you are doing right then (say, starting to charge or connecting a load), and it is saved in the diagnostic log next to the raw packets. Not needed for everyday use. Works only while “Log raw Bluetooth packets” is on.';

  @override
  String get settingsShowMarkBarNeedsRawLog =>
      'Turn on “Log raw Bluetooth packets” first to use this.';

  @override
  String get settingsLogMaxSizeLabel => 'Log size limit';

  @override
  String get settingsLogMaxSizeSub =>
      'Automatically rotates and overwrites when exceeded';

  @override
  String get settingsLogMaxUnlimited => 'Unlimited';

  @override
  String get settingsExportLogLabel => 'Export diagnostic log (.log)';

  @override
  String get settingsClearLogLabel => 'Clear diagnostic log';

  @override
  String get settingsLogEmpty => 'Diagnostic log is empty';

  @override
  String get settingsConnPriorityTitle => 'Link pace';

  @override
  String settingsConnPriorityRow(String value) {
    return 'Link pace: $value';
  }

  @override
  String get settingsConnPriorityNone => 'Default';

  @override
  String get settingsConnPriorityLowPower => 'Slower (if it keeps dropping)';

  @override
  String get settingsConnPriorityBalanced => 'Balanced';

  @override
  String get settingsConnPriorityHigh => 'Faster';

  @override
  String settingsConnPrioritySet(String value) {
    return 'Set to \"$value\" and saved.';
  }

  @override
  String settingsExportSubjectDiagLog(String appName) {
    return '$appName diagnostic log';
  }

  @override
  String get settingsReportLabel => 'Report a problem';

  @override
  String get settingsReportSub =>
      'Packs records and a note to send us by LINE or email';

  @override
  String get reportDialogTitle => 'Report a problem';

  @override
  String get reportDialogBody =>
      'This makes one zip file holding your data records (CSV), the diagnostic log, and the note you write below. After “Send”, choose the app to send it with.';

  @override
  String get reportNoteHint =>
      'What happened? (which vehicle, which battery, when)';

  @override
  String get reportNotePrivacy =>
      'Please don’t include phone numbers, addresses or other personal details.';

  @override
  String get reportSend => 'Send';

  @override
  String reportSubject(String appName) {
    return '$appName problem report';
  }

  @override
  String get reportDemoRefused => 'Demo mode has no records to report.';

  @override
  String get captureWizardReportNow => 'Report now';

  @override
  String get startupFailedTitle => 'Couldn\'t start';

  @override
  String get startupFailedBody =>
      'The database could not be opened. Try again first; if it keeps failing, resetting the database is the last resort (it deletes all records).';

  @override
  String get startupDowngradeTitle => 'App is older than your data';

  @override
  String startupDowngradeBody(int stored, int app) {
    return 'Your data was written by a newer version (schema v$stored); this build only supports v$app, so it was left untouched rather than risk damaging it. Please reinstall the newer app — your records are intact.';
  }

  @override
  String get startupRetry => 'Try again';

  @override
  String get startupResetDb => 'Reset database (deletes all records)';

  @override
  String get startupResetTitle => 'Reset the database?';

  @override
  String get startupResetBody =>
      'This permanently deletes all history, saved devices and settings.';

  @override
  String get exportResolutionTitle => 'Level of detail';

  @override
  String get exportResolutionMinute => 'One row per minute (averaged)';

  @override
  String get exportResolutionMinuteSub =>
      'Smaller file — easy to send by LINE or email.';

  @override
  String get exportResolutionSecond => 'One row per second (full detail)';

  @override
  String get exportResolutionSecondSub =>
      'Shows moment-to-moment changes such as a start-up surge. Much larger file.';

  @override
  String exportResolutionApproxSize(String size) {
    return 'About $size.';
  }

  @override
  String get exportScopeTitle => 'Export scope';

  @override
  String exportScopeThisDevice(String label) {
    return 'This device only ($label)';
  }

  @override
  String get exportScopeThisSession => 'This connection only';

  @override
  String get exportScopeAllDevices => 'All devices';

  @override
  String get settingsClearLogTitle => 'Clear diagnostic log';

  @override
  String get settingsClearLogBody =>
      'This will delete all raw TX/RX packet records on this device.';

  @override
  String get settingsLogCleared => 'Diagnostic log cleared';

  @override
  String get settingsAboutHeading => 'About';

  @override
  String get settingsVersionLabel => 'Version';

  @override
  String settingsVersionSub(String appName, String edition) {
    return '$appName $edition';
  }

  @override
  String get editionCommunity => 'Community Edition';

  @override
  String get editionPro => 'Pro';

  @override
  String get settingsCheckUpdateLabel => 'Check for updates';

  @override
  String get settingsStoreUpdateLabel => 'Update on Google Play';

  @override
  String get settingsStoreUpdateSub =>
      'New versions are released only on Google Play';

  @override
  String get settingsGithubLabel => 'GitHub project page';

  @override
  String get settingsProtocolDocLabel => 'Protocol document PROTOCOL.md';

  @override
  String get settingsCopyrightLabel => 'Copyright & disclaimer';

  @override
  String get settingsAboutDialogTitle => 'Copyright & disclaimer';

  @override
  String get settingsAboutDialogBody =>
      'This app is an independent, community-developed open-source tool based on public reverse-engineering research, communicating via Bluetooth with the RCE smart capacitor/battery you have purchased.\n\nThis project is not an official RCE product and has no affiliation with the manufacturer; it is intended solely for personal, non-commercial use by owners of the hardware.';

  @override
  String get settingsAboutDialogWarning =>
      'Do not re-lock after releasing the power cut-off; the device\'s own over-voltage / under-voltage / over-temperature protection remains active.';

  @override
  String get dashboardTelemetryStalled =>
      'Readings have stopped updating (the link is still up). This happens while the system suspends the app; turning on \"Keep monitoring in the background\" avoids it.';

  @override
  String get packLabelUnclassified => 'Unclassified (tap to set)';

  @override
  String get classPendingTitle => 'Identifying device';

  @override
  String get classPendingBody =>
      'Waiting for the device to report its type. Readings are hidden until then, because the same number means different things on a pack and on a power bank.';

  @override
  String get classPendingStalledTitle => 'Connection unstable';

  @override
  String classPendingStalledBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count polls have gone unanswered, so the device has not reported its type yet.',
      one:
          'A poll has gone unanswered, so the device has not reported its type yet.',
    );
    return '$_temp0';
  }

  @override
  String get classPendingTimeoutTitle => 'Device type unavailable';

  @override
  String get classPendingTimeoutBody =>
      'The device is sending readings but has not said what it is. Reconnecting usually fixes this.';

  @override
  String get classPendingRetryButton => 'Reconnect';

  @override
  String get packLabelChoose => 'Set device type';

  @override
  String get powerBankSocCaption => 'SOC · State of Charge';

  @override
  String get powerBankSocSubUnknown => 'NO READING';

  @override
  String get powerBankCurrentLabel => 'Current';

  @override
  String get powerBankDesignCapacityLabel => 'Rated Capacity';

  @override
  String get powerBankSocReadoutLabel => 'Charge SOC';

  @override
  String get powerBankOutputVoltageLabel => 'Output Voltage';

  @override
  String get powerBankInputVoltageLabel => 'Input Voltage';

  @override
  String get powerBankDirectionCharging => 'CHARGING';

  @override
  String get powerBankDirectionDischarging => 'DISCHARGING';

  @override
  String get powerBankDirectionIdle => 'STANDBY';

  @override
  String get packDirectionCharging => 'CHARGING';

  @override
  String get packDirectionDischarging => 'DISCHARGING';

  @override
  String get packDirectionIdle => 'AT REST';

  @override
  String get usbPortTypeA => 'Type-A';

  @override
  String get usbPortTypeC => 'Type-C';

  @override
  String get powerPathHeading => 'Energy Path';

  @override
  String powerPathWaiting(int seconds) {
    return 'Waiting for device · connected ${seconds}s';
  }

  @override
  String get powerPathPd => 'PD';

  @override
  String get powerPathAskWhichPort => 'Which port is this?';

  @override
  String get powerPathTagOther => 'Other / not sure';

  @override
  String powerPathTagSaved(String tag) {
    return 'Reported: $tag';
  }

  @override
  String get dashboardChartHeading => 'Live Trend';

  @override
  String get dashboardChartWaiting => 'Waiting for telemetry…';

  @override
  String get dashboardTrackCurrent => 'Main current';

  @override
  String get dashboardTrackCurrentDirectionKey => '+ charge · − discharge';

  @override
  String get dashboardTrackPvlt => 'Primary voltage';

  @override
  String get dashboardTrackTemperature => 'Temperature';

  @override
  String get powerBankTrackCurrent => 'Current';

  @override
  String get powerBankTrackCurrentDirectionKey => '+ charge · − discharge';

  @override
  String get powerBankTrackOutput => 'Output voltage';

  @override
  String get powerBankTrackInput => 'Input voltage';

  @override
  String get powerBankTrackSoc => 'Charge level SOC';

  @override
  String get capacitorTrackSvlt => 'Secondary voltage';

  @override
  String get capacitorChartNoCurrentNote =>
      'No current track: this unit reports a constant 0 A, which is not a measurement.';

  @override
  String get explainerSpeedTitle => 'How speed is measured';

  @override
  String get explainerGForceTitle => 'How G is measured';

  @override
  String get explainerWhatIsMeasured => 'What is measured';

  @override
  String get explainerWhatIsNotDone => 'What this does not do';

  @override
  String get explainerSpeedWhat =>
      'The speed the phone\'s GNSS chip reports (Doppler), not a figure derived from positions. Coordinates are never stored and never appear in an export.';

  @override
  String get explainerSpeedHoldingLead =>
      'When the signal drops, the number shown is a HELD one, not a measured one.';

  @override
  String get explainerSpeedHolding =>
      'Tunnels, underpasses and overpasses all do it. The screen says so, and after a while it changes to “no signal”. A number marked as held is not your speed right now.';

  @override
  String get explainerSpeedStillLead => 'Anything under 3 km/h reads 0.';

  @override
  String get explainerSpeedStill =>
      'A stationary GNSS receiver invents 1–3 km/h from position jitter, and 2 km/h at a red light is an error everyone spots. The cost is that wheeling the bike, or crawling, also reads 0.';

  @override
  String get explainerSpeedNotDone =>
      'No dead reckoning from the accelerometer (integration drifts), no background recording, no track.';

  @override
  String get explainerGForceWhat =>
      'The phone\'s accelerometer, with gravity removed by the OS. Calibration is how the app learns which way the phone is facing on the bike; without it there is no “forward” and no “left” to report.';

  @override
  String get explainerGForceLeanLead =>
      'Lateral G in a corner reads low. This is a physical limit of two-wheelers.';

  @override
  String get explainerGForceLean =>
      'A motorcycle leans through a corner, and the meter reads the component along the leaned body axis. The harder the corner, the larger the shortfall: about 4% at 0.3 g, 11% at 0.5 g, 22% at 0.8 g. Cars do not have this (they do not lean), so do not compare these numbers with a car\'s.';

  @override
  String get explainerGForceNotDone =>
      'No lean angle from the gyroscope, no speed or distance derived. Only what is measured.';

  @override
  String get settingsSpeedExplainerLabel => 'How speed is measured';

  @override
  String get settingsGForceExplainerLabel => 'How G is measured';

  @override
  String get homeEditLayout => 'Edit layout';

  @override
  String get unidentifiedTitle => 'Device not recognised';

  @override
  String get unidentifiedBody =>
      'This unit reports a device type this build does not know, so nothing can be shown for it — a layout chosen by guesswork would be worse than none.\n\nTap “Report a problem” below to send us the record; support for it can then be added in a later version.';

  @override
  String get devicesTabSaved => 'Saved';

  @override
  String get devicesTabScan => 'Scan';

  @override
  String get devicesUnsavedTitle => 'This device is not saved';

  @override
  String get devicesUnsavedBody =>
      'Save it to put it on the home page and keep its history.';

  @override
  String get devicesAutoConnectSkippedTitle =>
      'No automatic connection this time';

  @override
  String get devicesAutoConnectSkippedLastError =>
      'The previous connection problem has not been cleared, so opening this page made no attempt of its own. Use the button below to connect now.';

  @override
  String get devicesAutoConnectSkippedStalled =>
      'The previous connection stalled part-way through setup. Use the button below to connect now.';

  @override
  String get devicesSave => 'Save';

  @override
  String get devicesNoAdvertisedName => 'No advertised name';

  @override
  String get devicesLinkedNoAdvert =>
      'Linked · not advertising, so no scan finds it';

  @override
  String get fullscreenEnter => 'Full screen';

  @override
  String get fullscreenExit => 'Exit full screen';

  @override
  String get declaredRowAction => 'Model';

  @override
  String get declaredTitle => 'Set model';

  @override
  String get declaredBody =>
      'Tell us what this unit is. Anything you are not sure of can be left blank.';

  @override
  String get declaredNotDisplayed =>
      'This is collected for us to read; it changes nothing on your screens.';

  @override
  String get declaredSectionCategory => 'Type';

  @override
  String get declaredSectionModel => 'Model';

  @override
  String get declaredSectionRegion => 'Case standard';

  @override
  String get declaredSectionLabel => 'Label colour';

  @override
  String get declaredSectionCapacity => 'Nominal capacity';

  @override
  String get declaredSectionNote => 'Note';

  @override
  String get declaredOptional => 'optional';

  @override
  String get declaredClear => 'Clear';

  @override
  String get declaredCategoryMotorcycleCapacitor => 'Motorcycle capacitor';

  @override
  String get declaredCategoryCarCapacitor => 'Car capacitor';

  @override
  String get declaredCategoryMotorcycleBattery => 'Motorcycle battery';

  @override
  String get declaredCategoryCarBattery => 'Car battery';

  @override
  String get declaredCategoryPowerBank => 'Power bank';

  @override
  String get declaredGenerationGen1 => 'Gen 1';

  @override
  String get declaredGenerationGen2 => 'Gen 2';

  @override
  String get declaredGenerationFlagship => 'Flagship';

  @override
  String get declaredGroupOldGen => 'Old catalogue';

  @override
  String get declaredGroupNewGenB => 'New catalogue · B (65 mm case)';

  @override
  String get declaredGroupNewGenA => 'New catalogue · A (87 mm case)';

  @override
  String get declaredSectionRetrofit => 'Retrofit';

  @override
  String get declaredModelRetrofitLid => 'Retrofit smart lid';

  @override
  String get declaredRetrofitNotePrompt =>
      'You can tell us which battery is under the lid in the note below.';

  @override
  String get declaredNoteHint => 'Anything else worth telling us';

  @override
  String get declaredRegionJp => 'JIS (Japan)';

  @override
  String get declaredRegionEu => 'DIN (Europe)';

  @override
  String get declaredLabelOrange => 'Orange label';

  @override
  String get declaredLabelPurple => 'Purple label';

  @override
  String get declaredCapacityHint => 'e.g. 48, or 40B19L from the label';

  @override
  String get declaredCapacityFreeText =>
      'The four buttons are suggestions, not a list. Type whatever the label actually says.';

  @override
  String get declaredMismatchCapacitor =>
      'This unit did not report itself as a capacitor. You can still save — if it is hardware we have not seen, that is exactly what we want to know.';

  @override
  String get declaredMismatchBattery =>
      'This unit did not report itself as a battery. You can still save — if it is hardware we have not seen, that is exactly what we want to know.';

  @override
  String get declaredMismatchPowerBank =>
      'This unit did not report itself as a power bank. You can still save — if it is hardware we have not seen, that is exactly what we want to know.';

  @override
  String get declaredMismatchFlagship =>
      'This unit did not report itself as a flagship. You can still save — if it is hardware we have not seen, that is exactly what we want to know.';

  @override
  String get declaredHelpLine =>
      'If you are not sure how to fill this in, ask in the LINE community.';

  @override
  String get declaredModel60A => '6.0A';

  @override
  String get declaredModel60B => '6.0B';

  @override
  String get declaredModel90A => '9.0A';

  @override
  String get declaredModel50AhB => '5.0Ah-B';

  @override
  String get declaredModel75AhB => '7.5Ah-B';

  @override
  String get declaredModel100AhB => '10.0Ah-B';

  @override
  String get declaredModel50AhA => '5.0Ah-A';

  @override
  String get declaredModel75AhA => '7.5Ah-A';

  @override
  String get declaredModel100AhA => '10.0Ah-A';

  @override
  String get declaredModel125AhA => '12.5Ah-A';

  @override
  String get declaredModel175AhA => '17.5Ah-A';

  @override
  String get alertsEntryTitle => 'Warning notifications';

  @override
  String alertsEntrySummaryFull(String uv, String ov, String ot) {
    return 'Limits $uv – $ov V · $ot °C';
  }

  @override
  String alertsEntrySummaryTempOnly(String ot) {
    return 'Over-temperature limit $ot °C';
  }

  @override
  String get alertsEntrySummaryUnknown => 'Known once connected';

  @override
  String get alertsEntrySummaryUnrecognised =>
      'This device type is not recognised yet';

  @override
  String get alertsEntrySummaryUnsaved =>
      'Save this device first to set warnings';

  @override
  String get alertsEntryBadgeWatching => 'Watching';

  @override
  String get alertsEntryBadgeNotWatching => 'Not watching';

  @override
  String get alertsEntryBadgeGlobalOff => 'Not enabled';

  @override
  String get alertsEntryBadgeOff => 'Off';

  @override
  String get alertsEntryBadgeMuted => 'Muted';

  @override
  String get alertsPageTitle => 'Warning notifications';

  @override
  String get alertsDeviceSwitchTitle => 'Notify me about this device';

  @override
  String get alertsDeviceSwitchSub =>
      'While connected, tell me when a reading passes a limit';

  @override
  String get alertsDeviceSwitchSubTempOnly =>
      'While connected, tell me when it runs hot';

  @override
  String get alertsDeviceSwitchSubUnrecognised =>
      'This device type is not recognised yet';

  @override
  String get alertsThresholdsHeading => 'Limits';

  @override
  String get alertsLiveReadingHeading => 'Now';

  @override
  String get alertsRowOverVoltage => 'Over-voltage';

  @override
  String get alertsRowUnderVoltage => 'Under-voltage';

  @override
  String get alertsRowOverTemperature => 'Over-temperature';

  @override
  String get alertsRowAboveWarns => 'Warn above';

  @override
  String get alertsRowBelowWarns => 'Warn below';

  @override
  String get alertsValueUnset => 'Not set';

  @override
  String alertsVoltsValue(String v) {
    return '$v V';
  }

  @override
  String alertsCelsiusValue(String v) {
    return '$v °C';
  }

  @override
  String get alertsPendingTitle => 'Still identifying this device';

  @override
  String get alertsPendingBody =>
      'Which warnings this device can offer is known once it has said what it is. Nothing is switched off — there is simply nothing to show yet.';

  @override
  String get alertsPowerBankNoteTitle => 'Why is there no voltage warning?';

  @override
  String get alertsPowerBankNoteBody =>
      'A power bank reports CELL voltage (around 3.7 V), which is not the same quantity as a battery\'s or a capacitor\'s pack voltage — so we have nothing to judge it against.';

  @override
  String get alertsPowerBankOtNote =>
      'This device reports no warning limits, so 50 °C is the app’s own default.';

  @override
  String get alertsPowerBankOtEvidence =>
      'Highest observed across 49 captures: 40 °C';

  @override
  String get alertsUnrecognisedTitle =>
      'This device type is not recognised, so no warnings are offered.';

  @override
  String get alertsUnrecognisedBody =>
      'This device reports a type code we do not know yet. Until we can identify it, the app cannot tell which readings are normal — so it offers no warnings rather than a set of limits that may be wrong.';

  @override
  String alertsUnrecognisedDeviceType(String hex) {
    return 'device-type = $hex (not catalogued)';
  }

  @override
  String get alertsStillAvailableHeading => 'Still available';

  @override
  String get alertsStillAvailableBody =>
      'Live monitoring, history and export are unaffected — only warnings are switched off.';

  @override
  String get alertsMuteHeading => 'Pause';

  @override
  String get alertsMuteHourTitle => 'Mute for 1 hour';

  @override
  String get alertsMuteHourSub => 'Still counts after the app is closed';

  @override
  String get alertsMutedTitle => 'Muted';

  @override
  String alertsMutedSub(String time, String minutes) {
    return 'Until $time · $minutes min left';
  }

  @override
  String get alertsMuteInactive => 'Off';

  @override
  String get alertsMuteClear => 'Resume';

  @override
  String get alertsSessionMuteTitle => 'Not again this connection';

  @override
  String get alertsSessionMuteSub => 'Ends when the link drops';

  @override
  String get alertsUnsavedTitle => 'This device is not saved';

  @override
  String get alertsUnsavedBody =>
      'Warning settings are stored per device, so this one needs a name first.';

  @override
  String get settingsAlertsHeading => 'Warnings';

  @override
  String get settingsAlertsEnableLabel => 'Enable warning notifications';

  @override
  String get settingsAlertsEnableSub =>
      'While connected, notify me when a reading passes a limit';

  @override
  String get settingsAlertsPermissionLabel => 'System notification permission';

  @override
  String get settingsAlertsPermissionPending =>
      'Requested when you turn notifications on';

  @override
  String get settingsAlertsSustainLabel => 'How long before it counts';

  @override
  String get settingsAlertsSustainSub =>
      'So a momentary bad contact does not notify you';

  @override
  String get settingsAlertsRepeatLabel => 'Repeat reminder every';

  @override
  String get settingsAlertsRepeatSub => 'While one event is still going';

  @override
  String get settingsAlertsMaxLabel => 'Reminders per event';

  @override
  String get settingsAlertsMaxSub =>
      'After the limit it goes quiet until the reading recovers';

  @override
  String settingsAlertsSecondsValue(String n) {
    return '$n s';
  }

  @override
  String settingsAlertsMinutesValue(String n) {
    return '$n min';
  }

  @override
  String settingsAlertsCountValue(String n) {
    return '$n';
  }

  @override
  String get settingsAlertsLimitsTitle => 'What this feature can do';

  @override
  String get settingsAlertsLimitsBody =>
      'Detection only happens while the app is CONNECTED to the device. Nothing is checked after the link drops.';

  @override
  String get settingsAlertsStepDown => 'Decrease';

  @override
  String get settingsAlertsStepUp => 'Increase';

  @override
  String get settingsAlertsPermissionGranted => 'Allowed';

  @override
  String get settingsAlertsPermissionDenied =>
      'Refused — nothing will reach your phone';

  @override
  String get settingsAlertsPermissionUnknown => 'Not confirmed yet';

  @override
  String get settingsAlertsPermissionOpen => 'Open settings';

  @override
  String get settingsAlertsPermissionDeniedHelp =>
      'Warnings are still evaluated and still appear on the device screen — only the phone staying quiet is the difference.';

  @override
  String get alertsConsentTitle => 'Turn on warning notifications';

  @override
  String get alertsConsentIntro =>
      'Before you turn this on, what it does and does not do:';

  @override
  String get alertsConsentPointConnected =>
      'Detection only happens while the app is CONNECTED to a device. Nothing is checked after the link drops.';

  @override
  String get alertsConsentPointPermission =>
      'Next you will be asked to allow system notifications. You can refuse — warnings still appear on screen, your phone just stays quiet.';

  @override
  String get alertsConsentPointThresholds =>
      'Limits are set per device, under 「Warnings」 on each device\'s page.';

  @override
  String get alertsConsentEnable => 'Turn on';

  @override
  String get alertsChannelName => 'Warnings';

  @override
  String get alertsChannelDescription => 'A reading passed a limit you set';

  @override
  String get alertsNotificationOverVoltage => 'voltage too high';

  @override
  String get alertsNotificationUnderVoltage => 'voltage too low';

  @override
  String get alertsNotificationOverTemperature => 'temperature too high';

  @override
  String alertsNotificationTitle(String alias, String kind) {
    return '$alias · $kind';
  }

  @override
  String alertsNotificationBodyVolts(
    String reading,
    String threshold,
    String time,
  ) {
    return 'Now $reading V, limit $threshold V · $time';
  }

  @override
  String alertsNotificationBodyCelsius(
    String reading,
    String threshold,
    String time,
  ) {
    return 'Now $reading °C, limit $threshold °C · $time';
  }

  @override
  String get alertsBannerHeading => 'Warning raised';

  @override
  String alertsBannerRowVolts(String kind, String reading, String threshold) {
    return '$kind · now $reading V, limit $threshold V';
  }

  @override
  String alertsBannerRowCelsius(String kind, String reading, String threshold) {
    return '$kind · now $reading °C, limit $threshold °C';
  }

  @override
  String alertsBannerFor(String duration) {
    return 'for $duration';
  }

  @override
  String alertsBannerDurationSeconds(String n) {
    return '$n s';
  }

  @override
  String alertsBannerDurationMinutes(String n) {
    return '$n min';
  }

  @override
  String alertsBannerDurationHours(String h, String m) {
    return '$h h $m min';
  }

  @override
  String get alertsBannerUnsavedNote =>
      'This device is not saved, so this stays on screen and your phone will not ring.';

  @override
  String get alertsBannerSilencedNote =>
      'Notifications for this device are paused. The warning itself is still being tracked.';

  @override
  String get alertsBannerGloballyOffNote =>
      'Warning notifications are off in Settings. The warning itself is still being tracked.';

  @override
  String get alertsBannerOpen => 'Warnings';

  @override
  String get disconnectedUnreachableRunTitle => 'Cannot find this unit';

  @override
  String disconnectedUnreachableRunBody(int count) {
    return '$count attempts in a row could not reach it.';
  }

  @override
  String get disconnectedUnreachableRunHint =>
      'Check that it is nearby and still powered. If it has been moved, walk closer and try again.';

  @override
  String get blackBoxAsleepHint =>
      'The black box may be asleep. Turn on the headlight or blip the throttle, then try again.';

  @override
  String get alertsBannerUnsavedNoteBrief =>
      'Your phone will not ring for this one. The warning itself is still tracked.';

  @override
  String get alertsBannerCollapse => 'Collapse';

  @override
  String get alertsBannerExpand => 'Show the warning in full';

  @override
  String alertsBannerMore(String count) {
    return '+$count';
  }

  @override
  String get liveChartExpand => 'Full screen';

  @override
  String liveChartFrozen(String time) {
    return 'Disconnected · frozen at $time';
  }

  @override
  String get liveChartRestarted => 'Reconnected · recording restarted';

  @override
  String get demoEntryTitle => 'No device? Try a demo unit';

  @override
  String get demoEntrySubtitle => 'See every screen with simulated data';

  @override
  String get demoPickTitle => 'Choose a demo unit';

  @override
  String get demoBatteryName => 'Demo battery';

  @override
  String get demoCapacitorName => 'Demo capacitor';

  @override
  String get demoBatteryDesc =>
      '12 V smart battery · see cell voltages and protection status';

  @override
  String get demoCapacitorDesc => 'Super-capacitor · try the self-check';

  @override
  String get demoBanner => 'Demo mode · simulated data, no device connected';

  @override
  String get demoRowMeta => 'Simulated data · not a real device';

  @override
  String get demoBannerEnd => 'End demo';

  @override
  String get multiLinkSettingLabel => 'Multi-device connection management';

  @override
  String get multiLinkSettingInfo =>
      'A power bank connects on its own. Once on, group devices under “Vehicles” below.';

  @override
  String get multiLinkSettingSub =>
      'Starting the app connects nearby saved devices, up to 3.';

  @override
  String get multiLinkPowerBankDialogTitle => 'Power bank connects on its own';

  @override
  String get multiLinkPowerBankDialogBodyPause =>
      'A power bank needs the connection to itself. While you are on its page, other devices pause their updates and resume when you leave.';

  @override
  String get multiLinkPowerBankDialogBodyDisconnect =>
      'A power bank needs the connection to itself. While you are on its page, other devices disconnect for a moment and reconnect when you leave.';

  @override
  String get multiLinkPowerBankDialogEnter => 'Open';

  @override
  String get multiLinkPowerBankDialogDontAsk => 'Don\'t show again';

  @override
  String monitorBodyMultiLink(int count, String reading) {
    return 'Monitoring $count · $reading';
  }

  @override
  String get liveSecondaryPaused => 'Paused · showing the last values received';

  @override
  String get liveSecondaryHandingOff =>
      'Switching · making this the main connection';

  @override
  String get ensurePrimaryTitle => 'Switch connection first';

  @override
  String get ensurePrimaryBody =>
      'This action only runs on the main connection. The unit will be switched to the main connection first (about 2–4 s), then the command is sent.';

  @override
  String get ensurePrimarySwitch => 'Switch and run';

  @override
  String get ensurePrimaryFailed =>
      'Could not switch; nothing was sent. Please try again.';

  @override
  String get vehiclePersonal => 'Personal devices';

  @override
  String get vehicleUnnamed => 'Unnamed vehicle';

  @override
  String get vehicleOffline => 'offline';

  @override
  String vehicleOfflineBanner(String vehicle) {
    return 'None of $vehicle\'s devices are nearby. The app won\'t switch vehicles by itself — tap the title above to pick another one.';
  }

  @override
  String get vehiclePickerTitle => 'Choose a vehicle';

  @override
  String get vehiclePickerNearby => 'nearby';

  @override
  String vehiclePickerAdd(int count, int max) {
    return 'Add vehicle ($count/$max)';
  }

  @override
  String get vehiclePickerManage => 'Manage vehicles…';

  @override
  String get vehicleSettingsLabel => 'Vehicles';

  @override
  String get vehicleSettingsSub =>
      'Group devices by vehicle; Home shows and connects one vehicle at a time.';

  @override
  String vehicleSettingsSummary(String names, int count) {
    return '$names · $count vehicles';
  }

  @override
  String get vehicleHintTitle => 'Group your devices by vehicle';

  @override
  String get vehicleHintBodyOff =>
      'Turn on “Multi-device connection management” in Settings to keep each vehicle\'s devices together; the home page then shows one vehicle at a time.';

  @override
  String get vehicleHintBodyOn =>
      'Keep each vehicle\'s devices together; the home page then shows one vehicle at a time.';

  @override
  String get vehicleHintOpenSettings => 'Open Settings';

  @override
  String get vehicleHintSetUp => 'Set up vehicles';

  @override
  String get vehicleHintDismiss => 'Dismiss';

  @override
  String get vehiclesPageTitle => 'Vehicles';

  @override
  String get vehiclesPageEmpty =>
      'No vehicles yet. Without vehicles the home page works exactly as before.';

  @override
  String get vehicleEditorNewTitle => 'New vehicle';

  @override
  String get vehicleEditorTitle => 'Edit vehicle';

  @override
  String get vehicleEditorDone => 'Done';

  @override
  String get vehicleEditorName => 'Name';

  @override
  String get vehicleEditorNameHint => 'e.g. Car A';

  @override
  String get vehicleEditorNameNote =>
      'The name stays on this phone. It is never written to exports or problem reports.';

  @override
  String vehicleEditorDevices(int count, int max) {
    return 'Devices in this vehicle ($count/$max)';
  }

  @override
  String get vehicleEditorPowerBanks => 'Power banks';

  @override
  String get vehicleEditorNoDevices => 'No saved devices can be added here.';

  @override
  String get vehicleEditorPowerBankNote =>
      'Power banks go in Personal devices, not in a vehicle.';

  @override
  String get vehicleEditorEditLayout => 'Edit this vehicle\'s home layout';

  @override
  String get vehicleEditorDelete => 'Delete this vehicle';

  @override
  String vehicleEditorDeleteConfirm(String vehicle) {
    return 'Delete “$vehicle”? The devices themselves are kept.';
  }

  @override
  String get vehicleEditorDeleteAction => 'Delete';

  @override
  String vehicleSwitchedToast(String vehicle, String device) {
    return 'Home switched to $vehicle ($device belongs to it)';
  }

  @override
  String get devicesGroupUnassigned => 'No vehicle';

  @override
  String get vehicleErrorLimit => 'At most 5 vehicles.';

  @override
  String get vehicleErrorDeviceLimit => 'A vehicle holds at most 3 devices.';

  @override
  String get vehicleErrorPowerBankInCar =>
      'Power banks can only go in Personal devices.';

  @override
  String get vehicleErrorPersonalOnlyPowerBanks =>
      'Personal devices holds power banks only.';

  @override
  String get vehicleErrorUnknownClass =>
      'This device\'s type isn\'t known yet. Connect to it once, then add it.';

  @override
  String get vehicleErrorPersonalFixed =>
      'Personal devices can\'t be renamed or deleted.';

  @override
  String get vehicleErrorNotFound => 'That vehicle no longer exists.';

  @override
  String get thanksListLabel => 'Thanks';

  @override
  String thanksListCount(int count) {
    return '$count riders';
  }

  @override
  String thanksListReports(int count) {
    return '$count×';
  }

  @override
  String thanksStory1(String appName) {
    return '$appName has come this far because so many people took part.';
  }

  @override
  String get thanksStory2 =>
      'When the original manufacturer closed, the services and support that came after a sale stopped with it; but the products, and the people who use them, should not be forgotten.';

  @override
  String thanksStory3(String appName) {
    return 'Thank you to every owner who helped test, recorded data and sent feedback — you let us keep finding problems and improving features. $appName is more than a monitoring app: it is a bridge between past and future that keeps these devices in use.';
  }

  @override
  String get thanksStory4 =>
      'Thank you to everyone who has been part of this journey.';

  @override
  String thanksListFootnote(String date) {
    return 'Report counts as of $date. Sorted by digits, then letters, then Chinese stroke count; the number is how many reports each person sent. Names are shown as they were when reporting — to change yours or be left off, tell us through “Report a problem”.';
  }

  @override
  String get settingsPartnersLabel => 'Partners';

  @override
  String partnersLead(String appName) {
    return 'The partners who helped $appName take shape.';
  }

  @override
  String get partnerEjIntro1 =>
      'EJ AUTO WORKSHOPS is an authorised dealer of RCE products, specialising in the sale, installation and after-sales service of batteries and electrical parts for all kinds of vehicles and machinery.';

  @override
  String partnerEjIntro2(String appName) {
    return 'It took part in testing $appName, sharing real-world feedback and experience to help the app keep improving in stability and ease of use.';
  }

  @override
  String get partnerEjIntro3 =>
      'From sales and technical know-how to after-sales service, it keeps offering better support.';

  @override
  String get partnerMooooreIntro1 =>
      'MOOOORE specialises in medical informatics and in integrating software with hardware.';

  @override
  String get partnerMooooreIntro2 =>
      'We bring the same skills to batteries: letting a phone read these batteries and capacitors over Bluetooth, and keeping the app maintained and updated, so owners can go on using their own devices after the manufacturer closed.';

  @override
  String get partnerLinkFacebook => 'Facebook';

  @override
  String get partnerLinkMap => 'Google Maps';

  @override
  String get partnerLinkWebsite => 'Website';

  @override
  String get partnerLinkContact => 'Contact us';
}
