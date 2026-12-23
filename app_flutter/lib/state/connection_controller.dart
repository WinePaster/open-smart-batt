/// OpenSmartBatt — connection controller (mockup screens 1-3 connection flow).
///
/// Adapts [BleService] (streams + futures) into a [ChangeNotifier] the UI can
/// `watch`. Owns: scan lifecycle, the single connection, derived online state,
/// the discovered-device list, adapter state, and best-effort auto-reconnect.
///
/// SAFETY: only the documented release (mode 0x06 + auth) is proven-safe; this
/// controller exposes [releaseCutOff] for that path and a generic [switchMode]
/// the UI must gate. It never auto-sends mode codes.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
// For [PlatformException] — the shape the darwin plugin's "id unknown" answer
// arrives in. See [ConnectionController.isUnknownPeripheralError].
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show
        BluetoothAdapterState,
        ErrorPlatform,
        FbpErrorCode,
        FlutterBluePlusException;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../ble/ble.dart';
import '../config/app_config.dart';
import '../data/data.dart';
import '../demo/demo.dart';
import '../models/models.dart';
import '../platform/platform.dart';
import '../protocol/protocol.dart';
import 'background_window_tracker.dart';
import 'device_controller.dart';
import 'multi_link_controller.dart';
import 'device_facts_controller.dart';
import 'pack_class_resolver.dart';
import 'session_context.dart';
import 'settings_controller.dart';
import 'telemetry_health.dart';

/// The error codes that are facts about the PHONE'S RADIO, not about any one
/// unit.
///
/// They are the reason [ConnectionError] has a NULLABLE device: a radio that is
/// off is equally true of every device on the list, so filing one of these under
/// the unit that happened to be the connect target would make it disappear from
/// every other unit's screen — which is the opposite of the FB-86 defect, and
/// just as wrong.
///
/// 🔴 This is the SAME set the failure copy calls `radioCodes` (that name is now
/// an alias of this one). It lives here because the controller is what produces
/// the codes and now has to classify them, and two hand-kept copies of a code
/// set is precisely the drift `gaveUpCodes` already paid for once.
const radioLevelErrorCodes = <String>{
  'bluetooth_off',
  'bluetooth_unauthorized',
  'permission_denied',
};

/// What the identity check (design 0068 C) has been able to say about the link
/// currently held — THREE answers, not two.
///
/// 🔑 design 0078 Q4. The controller used to carry a single `_identityMismatch`
/// bool, and `false` meant two entirely different things: "we compared the
/// wire's `0x38` against the saved record and they agree" and "we have not
/// compared anything — no record, no address on that record, or no `0x38` has
/// arrived yet". Nothing downstream could tell a verified link from an
/// unverifiable one, so nothing downstream could act on verification at all.
///
/// FB-93 (design 0077 Q1) is the caller that needs the distinction, which is
/// why it is added here rather than there: both features read the same few
/// lines of [ConnectionController._verifyIdentity], and splitting the change
/// across two releases would mean touching that method twice.
///
/// ⚠️ [verified] is a statement about THIS link, not about the unit: it is
/// reset by every [ConnectionController.connect]. And [unchecked] is not a
/// weaker [mismatch] — a first connect has no yardstick, only something to
/// learn, and treating "cannot tell" as "wrong unit" is precisely the naive
/// implementation design 0068 warns about.
enum IdentityVerdict {
  /// Nothing to compare yet (or ever): no saved record, no stored MAC on it, or
  /// no `0x38` frame so far. The state every connection starts in.
  unchecked,

  /// The wire's `0x38` matched the address the saved record holds. Positive:
  /// this link has been shown to be the unit that was asked for.
  verified,

  /// The wire's `0x38` disagreed with the saved record. The link is dropped and
  /// `wrong_device` is filed; see [ConnectionController._verifyIdentity]. Until
  /// the next [ConnectionController.connect] nothing that link sends is
  /// persisted or shown as `liveMac` (2026-12-24 review).
  mismatch,
}

/// A connection error TOGETHER WITH the unit it is a fact about (FB-86).
///
/// 🔴 WHY THIS TYPE EXISTS. The controller used to hold the error as a bare
/// `String?`, and attribution was a rule each consumer applied by hand: the
/// failure card passed `mine ? conn.lastError : null`, the row badge made
/// `isCurrentDevice` a required parameter — and the automatic-connect gate,
/// added later and three hundred lines away in the same file, simply forgot. A
/// connect to A that failed then blocked B's page from ever trying, while B's
/// own failure card was correctly suppressed, so the screen said "not connected"
/// and the app had deliberately not tried. That is FB-86, and it is what a rule
/// enforced by self-discipline produces the moment a fourth consumer is written.
///
/// So the attribution moved INTO the value. There is no way to read the code out
/// of [ConnectionController] without naming a unit ([ConnectionController
/// .lastErrorFor]) — the bare `lastError` getter is gone — and the one
/// unattributed accessor left is named [ConnectionController
/// .lastErrorUnattributed], whose call sites `last_error_attribution_test.dart`
/// pins to an allowlist.
///
/// The rule this encodes is the one `liveMac`'s comment already stated for
/// "every other live reading", and the one FB-41/FB-42 were about.
@immutable
class ConnectionError {
  const ConnectionError(this.code, {required this.deviceId, this.requestedId});

  /// The code a screen branches on (`device_unreachable`, `bluetooth_off`, …).
  final String code;

  /// The unit this is a fact about, or null when it is a fact about the RADIO
  /// and therefore true of all of them. See [radioLevelErrorCodes].
  final String? deviceId;

  /// The id the USER asked for, when it is not the one we dialled.
  ///
  /// 🔴 FB-87 ①. An iOS rebind dials a different id than the saved record holds
  /// ([ConnectionController.connectToSaved]), and every screen is keyed by the
  /// SAVED id — the detail page by `widget.deviceId`, the list row by `d.id`,
  /// and nothing anywhere writes the new id back onto the record (design 0057
  /// forbids re-keying: `history.device_id` holds BLE ids). So an error filed
  /// only under the dialled id answers `null` on every screen the user can
  /// actually be looking at, which is FB-86's symptom returning by another door.
  ///
  /// Both ids answer, deliberately. The failure is a fact about the attempt, and
  /// the attempt had two names.
  final String? requestedId;

  /// The code, but ONLY if it is a fact about [unitId].
  ///
  /// A radio-level error ([deviceId] null) answers for every unit, including a
  /// caller that has no unit at all (`unitId == null`) — the dashboard's own
  /// disconnected state is such a caller.
  /// ⚠️ `requestedId != null` first, and it is not defensive noise: without it
  /// a caller passing null — the dashboard's unattributed placeholder does —
  /// would match a null [requestedId] and be handed another unit's failure,
  /// which is the exact bug this class exists to prevent.
  String? codeFor(String? unitId) =>
      deviceId == null ||
              deviceId == unitId ||
              (requestedId != null && requestedId == unitId)
          ? code
          : null;

  @override
  String toString() {
    if (deviceId == null) return code;
    final asked = requestedId == null ? '' : '←$requestedId';
    return '$code@$deviceId$asked';
  }
}

/// The unit a mode-write flow is for: the primary link's device id and its
/// session (one connection) when the flow took it — see
/// [ConnectionController.captureModeWriteTarget].
///
/// 2026-12-24 review: a flow (auth, its read-back, a 2 s lead, the mode write,
/// its read-back, a 3 s watch, retries) runs for up to ~20 s and every write
/// used to go to whatever the primary link was at that moment. Passing this as
/// `target` makes each step refuse instead. The session is part of it so that
/// a reconnect to the SAME unit mid-flow also stops the flow: the standalone
/// auth the flow sent belonged to the connection that dropped.
@immutable
class ModeWriteTarget {
  const ModeWriteTarget._(this.deviceId, this.sessionId);

  /// The primary link's device id when the target was taken. Null only when
  /// no link reports one (test transports); the check then requires that
  /// still to be so.
  final String? deviceId;

  /// [SessionContext.sessionIdFor] [deviceId] when the target was taken.
  final int? sessionId;

  @override
  bool operator ==(Object other) =>
      other is ModeWriteTarget &&
      other.deviceId == deviceId &&
      other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(deviceId, sessionId);
}

/// Where a [ModeWriteTarget] stands — [ConnectionController
/// .modeWriteTargetState].
///
/// Three states, not two, because a plain drop and a change of unit call for
/// different answers. A write is refused unless [held]. A WATCH treats
/// [linkDown] as "no reading" — the flow's own link-lost handling then says
/// what it always said (after a cut-off: the pack may already be cut off,
/// reconnect and release) — and stops only on [other].
enum ModeWriteTargetState {
  /// The link held is the target's unit, on the target's connection.
  held,

  /// The target's connection has ended and no other unit has taken the
  /// primary link (yet).
  linkDown,

  /// Another unit is the primary, or the same unit on a new connection.
  other,
}

/// Live BLE connection + scan state for the UI.
class ConnectionController extends ChangeNotifier {
  ConnectionController(
    this._ble, {
    required SettingsController settings,
    DeviceController? devices,
    DeviceFactsController? facts,
    LogRepo? logs,
    SessionContext? session,
    String? appBuild,
    MonitorService? monitor,
    PendingWrites? pending,
    AutoConnectArmRepo? autoConnectArm,
    SelfCheckRepo? selfChecks,
    AppConfig config = AppConfig.open,
  }) {
    // Before any subscription below, so no link event can read an unset seed.
    _notifyTitle = config.appName;
    _notifyTitleConnecting = config.appName;
    _notifyTitleStalled = config.appName;
    _settings = settings;
    _devices = devices;
    _facts = facts;
    _logs = logs;
    _armRepo = autoConnectArm;
    _selfCheckRepo = selfChecks;
    // review Q2: with a repo, nothing is known about past checks until
    // [restoreSelfChecks] runs — see [selfCheckFailedBefore]. Without one
    // (a harness, a test) this run's memory is all there is, as before.
    _selfChecksKnown = selfChecks == null;
    _pending = pending ?? PendingWrites();
    _session = session ?? SessionContext();
    _appBuild = appBuild;
    _monitor = monitor ?? NoopMonitorService();
    _linkSub = _ble.linkState.listen(_onLinkState);
    _scanSub = _ble.scanResults.listen(_onScanResults);
    _scanningSub = _ble.scanning.listen(_onScanning);
    _adapterSub = _ble.adapterState.listen(_onAdapterState);
    _telemetrySub = _ble.telemetry.listen(_onTelemetrySample);
    // FB-53: the transport's own diagnostics, straight onto the always-on
    // event path. Subscribed unconditionally — see [_onDiagnostic].
    _diagnosticsSub = _ble.diagnostics.listen(_onDiagnostic);
    _monitorStopSub = _monitor.onStopRequested.listen((_) => _onMonitorStop());
    _lastAutoReconnect = _settings.autoReconnect;
    _settings.addListener(_onSettingsChanged);
  }

  /// [SettingsController.autoReconnect] as the last [_onSettingsChanged] saw
  /// it — the edge [_standDownAutoReconnect] fires on.
  bool _lastAutoReconnect = true;

  void _onSettingsChanged() {
    _updateWakelock();
    final auto = _settings.autoReconnect;
    if (_lastAutoReconnect && !auto) _standDownAutoReconnect();
    _lastAutoReconnect = auto;
    _updateMonitor();
  }

  /// The user turned 自動重連 off: withdraw what is already pending.
  ///
  /// 🔴 2026-11-18 user report. Every rung of the backoff ladder re-reads the
  /// setting when it fires, but an iOS hand-off ([_armAutoConnect]) is a
  /// connect registered with CoreBluetooth: nothing of ours runs before the OS
  /// delivers it, so turning the setting off left it in force for up to the
  /// whole watchdog — and the battery the user wanted left alone came back.
  /// Cancelled the way the watchdog cancels one ([_onAutoConnectExpired]),
  /// minus the error: the user asked for this, nothing failed.
  ///
  /// A connect already IN FLIGHT (a rung that fired, `connecting`) is left to
  /// finish; it cannot be told apart from the user's own tap at this layer,
  /// and its failure does not reschedule ([_scheduleReconnect]'s guards).
  ///
  /// It also withdraws a hand-off ADOPTED at cold start ([_adoptRestoredArm]),
  /// which has no watchdog of its own. That case is reached at every launch
  /// with the setting off, not only by a toggle: [restoreArm] runs before
  /// `settings.load()`, while the setting still reads its default (on), and
  /// the load's own notify is the on → off edge this method fires on.
  void _standDownAutoReconnect() {
    final armed = isAutoConnectArmed;
    final retrying = isRetrying;
    // Not yet `connected`: a restored link that already came up is a live
    // link, and the setting does not cut those.
    final adopted = _adoptedRestoreId != null &&
        (_link == BleLinkState.connecting ||
            _link == BleLinkState.disconnected);
    if (!armed && !retrying && !adopted) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _event('auto-reconnect: stood down — the setting was turned off '
        '(armed=$armed retrying=$retrying adopted=$adopted)');
    if (armed || adopted) {
      // Armed ⇒ not `connected` (that event stands the watchdog down), so
      // this cancels only the pending OS connect, never a live link. First,
      // while [_restoredArm] still says a row may exist, so the row goes too.
      _cancelAutoConnectWatchdog();
      if (adopted) {
        // The cold-start episode is closed by the user, not unresolved.
        _restoredArm = null;
        _coldReconcileTimer?.cancel();
        _coldReconcileTimer = null;
      }
      unawaited(_ble.disconnect().catchError((Object _) {}));
    }
    notifyListeners();
  }

  /// Keep the screen awake while connected, when the user enabled the option.
  /// Re-evaluated on link state changes and whenever the setting toggles.
  ///
  /// Note this is only about the *display*. Background execution is
  /// [_updateMonitor]'s job. The two used to share a single setting named for
  /// background keep-alive that in fact did nothing but hold the screen on —
  /// the name promised something no line of code delivered. They are separate
  /// settings now because they cost the user different things (battery vs a lit
  /// screen) and only one of them actually keeps telemetry flowing.
  void _updateWakelock() {
    final shouldKeep = keepsScreenAwake;
    // Fire-and-forget; ignore platform errors (e.g. in unit tests / unsupported
    // platforms where the plugin channel is absent).
    unawaited(WakelockPlus.toggle(enable: shouldKeep).catchError((_) {}));
  }

  /// Start/stop the foreground service that keeps this process at foreground
  /// importance while connected. Without it the OS freezes the process once the
  /// screen goes off and the 1 Hz keep-alive stops firing — the GATT link stays
  /// up throughout, so nothing reports a disconnect and the readings simply
  /// stop, then arrive as a backlog burst when the process thaws.
  void _updateMonitor() {
    // design 0097 §2.2: no "connected" notification for a unit that does not
    // exist, and nothing to keep alive in the background.
    //
    // design 0103: secondary links count as "connected" for the monitor —
    // otherwise a phone watching two units with no primary link would be
    // frozen by the OS the moment the screen goes off.
    //
    // 2026.11.12/005: and, where the platform says so, through an auto-
    // reconnect of a link that dropped — see
    // [MonitorService.holdsThroughReconnect]. Stopping on the drop is what let
    // Android freeze the ladder that was supposed to bring the link back.
    //
    // 2026.11.23/002: the same for a secondary link's retry. With no primary
    // the ladder above is never running, so the last secondary's drop stopped
    // the service and the retry timer froze with the app.
    final shouldRun = (isAnyOnline ||
            (_monitor.holdsThroughReconnect &&
                (_autoReconnecting || _secondaryReconnecting))) &&
        _settings.backgroundMonitoring &&
        !_ble.isDemoLink;
    final secondaryLive = (_multiLink?.onlineCount ?? 0) > 0;
    if (shouldRun == _monitorRunning) {
      // Online ⇄ reconnecting with the service up the whole time: the title
      // has to follow, and nothing else would push it.
      if (shouldRun &&
          (isOnline != _monitorOnline ||
              secondaryLive != _monitorSecondaryOnline)) {
        _monitorOnline = isOnline;
        _monitorSecondaryOnline = secondaryLive;
        unawaited(_monitor.update(_buildNotification()));
      }
      return;
    }
    _monitorOnline = isOnline;
    _monitorSecondaryOnline = secondaryLive;
    _monitorRunning = shouldRun;
    if (shouldRun) {
      _lastNotifyAt = null;
      // Forget the previous connection's health, so this one's first real
      // transition always pushes rather than comparing equal to a state that
      // belonged to a link that is gone.
      _lastHealth = null;
      unawaited(_startMonitor());
    } else {
      unawaited(_monitor.stop());
    }
    // The monitor's engagement is one of the pacing gate's three inputs, so
    // every transition here re-evaluates it — this is what re-arms pacing when
    // an auto-reconnect brings the link back DURING a background window, and
    // what stands it down when the setting is toggled off mid-connection.
    _updateKeepAlivePacing();
  }

  /// Keep `BleService`'s keep-alive trigger in step with where execution
  /// actually comes from (design 0047 Phase 1).
  ///
  /// Three inputs, one writer: monitoring engaged ([_monitorRunning] — link
  /// online AND the setting on), a platform strategy that wants it
  /// ([MonitorService.pacesKeepAliveInBackground] — true ONLY for
  /// [IosMonitorService], which is hard condition 1's Android guarantee), and
  /// the app really being backgrounded ([BackgroundWindowTracker.inBackground]
  /// — the instrument Phase 0 landed, reused rather than duplicated). The
  /// setter is idempotent, so calling from every edge that can move an input
  /// costs nothing.
  ///
  /// Foreground iOS deliberately stays timer-driven: `resumed` closes the
  /// bg-window and this immediately hands the keep-alive back to the timer, so
  /// the FB-53-era foreground behaviour — including the resume probe's
  /// `pokeKeepAlive` — is untouched.
  void _updateKeepAlivePacing() {
    final active = _monitorRunning &&
        _monitor.pacesKeepAliveInBackground &&
        _bgWindow.inBackground;
    _ble.setNotifyDrivenKeepAlive(active);
    // design 0103: the secondary links follow the same regime.
    _multiLink?.setNotifyDrivenKeepAlive(active);
  }

  Future<void> _startMonitor() async {
    // Ask for POST_NOTIFICATIONS (Android 13+) but do NOT gate on the answer.
    // A denied prompt hides the notification; the service — and therefore the
    // BLE loop — still runs. Treating it as a prerequisite would hand us a
    // "user declined notifications, background monitoring silently dead" bug.
    await _ble.ensureNotificationPermission();
    if (!_monitorRunning) return; // toggled off while the prompt was up
    await _monitor.start(_buildNotification());
  }

  /// User tapped "stop" on the ongoing notification (or the system reclaimed
  /// the service). Drop the link rather than leaving it running invisibly.
  void _onMonitorStop() {
    if (!_monitorRunning) return;
    _monitorRunning = false;
    _updateKeepAlivePacing();
    // Stop while reconnecting means stop reconnecting too — otherwise the next
    // rung would bring the link (and the service) straight back.
    if (isOnline || _autoReconnecting) unawaited(disconnect());
    // design 0103: "stop" stops every link, not only the primary.
    _multiLink?.onMonitorStopped();
  }

  /// A secondary link that was live is retrying (2026.11.23/002); see
  /// [MultiLinkController.reconnectingCount].
  bool get _secondaryReconnecting => (_multiLink?.reconnectingCount ?? 0) > 0;

  /// An auto-reconnect ladder is under way for a link that existed: a rung is
  /// pending or in flight, the user has not let go, and it has not given up.
  ///
  /// `_reconnectAttempts > 0` is the ladder's own record that it started
  /// ([_scheduleReconnect] increments before arming); `ready` and a manual
  /// connect reset it. A first connect that never reached `connected` never
  /// starts the ladder (FB-53), so it never holds the service either.
  bool get _autoReconnecting {
    final id = _desiredDeviceId;
    return id != null &&
        !isOnline &&
        !_manualDisconnect &&
        _settings.autoReconnect &&
        _reconnectAttempts > 0 &&
        lastErrorFor(id) != 'reconnect_exhausted';
  }

  /// Watch the link's telemetry freshness so the notification can stop lying.
  ///
  /// Wired by [AppServices] once both controllers exist. Without it the
  /// notification says "monitoring" from `ready` until disconnect, whatever is
  /// or is not arriving — the state that made an orphaned service
  /// indistinguishable from a healthy one (design 0038 §1.2 e).
  void bindTelemetryHealth(TelemetryHealth health) {
    _health?.removeListener(_onHealthChanged);
    _health = health;
    _lastHealth = (health.hasTelemetry, health.telemetryStalled);
    health.addListener(_onHealthChanged);
  }

  /// Push the notification when — and only when — the health state CHANGES.
  ///
  /// [TelemetryController] notifies on every sample, so the early return is
  /// load-bearing, not tidiness: without it this would post at 1 Hz.
  ///
  /// Deliberately does NOT touch [_lastNotifyAt]. The throttle exists to stop
  /// 1 Hz posting; a state transition is rare (bounded below by the 2 s stall
  /// check) and the user is looking at the result right now — the same reason
  /// [setNotificationStrings] pushes straight through. Letting the next body
  /// update through immediately is also what you want on recovery: fresh
  /// numbers the moment they come back, not five seconds later.
  void _onHealthChanged() {
    final h = _health;
    if (h == null) return;
    final now = (h.hasTelemetry, h.telemetryStalled);
    if (now == _lastHealth) return;
    _lastHealth = now;
    if (_monitorRunning) unawaited(_monitor.update(_buildNotification()));
  }

  /// Which of the three titles the current health state calls for.
  ///
  /// ⚠️ [TelemetryHealth.hasTelemetry] is tested FIRST and the order is not
  /// interchangeable: `lastSampleAt` is seeded at `ready`, so a link that has
  /// never said a word also goes `stalled` after the threshold. Reading
  /// `telemetryStalled` first would label it "no data" and hang a
  /// last-updated clock on it for a reading that never existed.
  String get _stateTitle {
    // design 0103: with no primary link the health watch has nothing to say,
    // but the secondaries are streaming — the plain title is the true one.
    if (!isOnline && (_multiLink?.onlineCount ?? 0) > 0) return _notifyTitle;
    // Held through an auto-reconnect (2026.11.12/005): there is no link, so
    // "monitoring" would be a lie and "no data" would hide that we are trying.
    if (!isOnline) return _notifyTitleConnecting;
    final h = _health;
    if (h == null) return _notifyTitle; // nothing bound (iOS, tests)
    if (!h.hasTelemetry) return _notifyTitleConnecting;
    return h.telemetryStalled ? _notifyTitleStalled : _notifyTitle;
  }

  /// The reading line, stamped with its own clock time once it is stale.
  String get _stateBody {
    final h = _health;
    if (h == null || !h.hasTelemetry || !h.telemetryStalled) return _notifyBody;
    return formatStaleMonitorBody(_notifyBody, h.lastTelemetryAt);
  }

  MonitorNotification _buildNotification() => MonitorNotification(
        title: _stateTitle,
        body: _stateBody,
        stopLabel: _notifyStopLabel,
        channelName: _notifyChannelName,
        channelDescription: _notifyChannelDescription,
      );

  /// Hand the localized, non-numeric notification strings to the controller.
  ///
  /// Called once when the locale resolves (and again if the user switches
  /// language) — NOT per telemetry sample. The live reading is formatted from
  /// the samples this controller already receives, so the UI never has to push
  /// a notification update from a build method.
  ///
  /// Three titles, because one sentence cannot honestly cover three states:
  /// connected-and-flowing, connected-but-nothing-has-arrived-yet, and
  /// stalled. The reading line stays free of translated words (see
  /// [formatMonitorBody]), so the state has to ride the title.
  void setNotificationStrings({
    required String title,
    required String titleConnecting,
    required String titleStalled,
    required String stopLabel,
    required String channelName,
    required String channelDescription,
  }) {
    if (title == _notifyTitle &&
        titleConnecting == _notifyTitleConnecting &&
        titleStalled == _notifyTitleStalled &&
        stopLabel == _notifyStopLabel &&
        channelName == _notifyChannelName &&
        channelDescription == _notifyChannelDescription) {
      return;
    }
    _notifyTitle = title;
    _notifyTitleConnecting = titleConnecting;
    _notifyTitleStalled = titleStalled;
    _notifyStopLabel = stopLabel;
    _notifyChannelName = channelName;
    _notifyChannelDescription = channelDescription;
    // Push straight through (bypassing the throttle): a language change is
    // rare and the user is looking at the result right now.
    if (_monitorRunning) unawaited(_monitor.update(_buildNotification()));
  }

  /// Refresh the ongoing notification's reading line.
  ///
  /// THROTTLED to [notificationInterval]: telemetry is 1 Hz, but posting a
  /// notification that often is a measurable battery cost and the system
  /// rate-limits it anyway, so the extra posts would be dropped regardless.
  void _updateNotificationBody(TelemetrySample s) {
    if (!_monitorRunning) return;
    // design 0103 D7: 「監看中 N 台」＋ the latest reading, while secondaries
    // are up. Null (and so unchanged) in a normal build.
    final body = _multiLink?.notificationBody(s) ?? formatMonitorBody(s);
    if (body == _notifyBody && _lastNotifyAt != null) return;
    final now = DateTime.now();
    final last = _lastNotifyAt;
    if (last != null && now.difference(last) < notificationInterval) return;
    _notifyBody = body;
    _lastNotifyAt = now;
    unawaited(_monitor.update(_buildNotification()));
  }

  /// Minimum gap between ongoing-notification updates.
  static const Duration notificationInterval = Duration(seconds: 5);

  final BleService _ble;
  late final MonitorService _monitor;
  bool _monitorRunning = false;

  /// Whether the link was online the last time [_updateMonitor] ran with the
  /// service up — so an online ⇄ reconnecting edge re-posts the title.
  bool _monitorOnline = false;

  /// Whether a secondary link was live when the notification was last pushed
  /// — the title's other input while there is no primary (2026.11.23/002).
  bool _monitorSecondaryOnline = false;
  DateTime? _lastNotifyAt;
  /// Pre-l10n seeds for the three ongoing-notification titles, replaced by
  /// [setNotificationStrings] on the first frame. Seeded from the injected
  /// [AppConfig] rather than written here (FB-109, extended): a pro build must
  /// not name itself after the open one, not even for one frame.
  late String _notifyTitle;
  late String _notifyTitleConnecting;
  late String _notifyTitleStalled;
  String _notifyBody = '';
  String _notifyStopLabel = '';
  String _notifyChannelName = '';
  String _notifyChannelDescription = '';
  TelemetryHealth? _health;
  (bool, bool)? _lastHealth;

  /// True while the background monitor is engaged.
  ///
  /// ⚠️ This is NOT "a foreground service is running". It tracks the SETTING
  /// plus the link, with no platform check: on Android it mirrors the
  /// foreground service, on iOS (since design 0047 Phase 1) it mirrors
  /// [IosMonitorService.engaged] — which starts no service and posts no
  /// notification — and on desktop/tests it reads true with nothing behind it
  /// at all. The stale banner used to branch on it and consequently told iOS
  /// users to go and change an Android battery setting; it no longer does, and
  /// no UI branches on this today. Do not reintroduce one without adding the
  /// platform check this flag lacks.
  bool get monitorRunning => _monitorRunning;
  late final SettingsController _settings;
  late final DeviceController? _devices;

  /// design 0057's identity cache — 🔴 **WRITE-ONLY from this controller.**
  ///
  /// Routing reads `saved_devices` and nothing else: [_seedClass], the lookup in
  /// [connect] that fills it, [resolvedClass] and [routing] are all untouched by
  /// this field, and must stay that way. The reason is the owner's, verbatim:
  /// deleting a device means「就是當一個陌生的裝置重新開始」— which is only true
  /// while the next connection has no memory to fall back on. A cache read here
  /// would give it one, and the first symptom would be that a unit the user
  /// deleted came back already classified, skipping the identification the
  /// deletion was meant to redo. T57-3 in `device_facts_test.dart` is the guard.
  late final DeviceFactsController? _facts;

  /// In-flight log/device writes, so teardown can wait for them before the
  /// database closes. See [PendingWrites] for the race this closes.
  late final PendingWrites _pending;

  /// The tracker, so a composition root can drain it (see `AppServices`).
  PendingWrites get pendingWrites => _pending;

  /// Where an armed autoConnect is persisted so it can outlive this process
  /// (design 0060 / FB-67), or null.
  ///
  /// Nullable on the design 0057 precedent: a controller built without one
  /// behaves exactly as it did before 0060 — the arm stays in memory, dies with
  /// the process, and no cold start reconciles anything. That keeps every test
  /// harness that does not care about the table out of it entirely, and it is
  /// what makes the "no row" path (§6 R4) provably free of side effects.
  late final AutoConnectArmRepo? _armRepo;
  late final SelfCheckRepo? _selfCheckRepo;
  LogRepo? _logs;
  late final SessionContext _session;

  /// Which unit/connection recorded rows are attributed to — the `device_id` /
  /// `session_id` pair stamped on every diagnostic-log and history row so an
  /// export can be scoped to one unit. Shared with [TelemetryController]
  /// (rather than each deriving its own) so the two can never disagree about
  /// whose data a row is.
  SessionContext get session => _session;

  /// Record a connection/scan/error event to the diagnostic log (always on —
  /// these are cheap and are what users export when something fails).
  ///
  /// Scan-time events legitimately carry a null device id (no connection yet);
  /// they stay unattributed rather than being filed under the previous unit.
  /// [deviceId] overrides the session's attribution for lines that name a
  /// target before any session exists — `connect → X` and its failures. It does
  /// NOT open a session: the attempt has not started, and `sessionId` staying
  /// null says so honestly.
  ///
  /// 🔴 That last sentence was FALSE from `93e967a` (shipped in v0.6.12) until
  /// this fix. The override was applied to `deviceId` alone while
  /// `sessionId` kept reading `_session.sessionId` — and the case the override
  /// exists for is precisely the one where a session IS live: [connect] writes
  /// `connect → X` BEFORE tearing the previous link down, so while unit Y was
  /// connected the row went out as `device_id=X, session_id=<Y's session>`.
  ///
  /// `LogRepo.exportLog` sections on deviceId/sessionId/appBuild, so that single
  /// row minted a one-line section header claiming Y's connection number for X,
  /// and in an all-devices export the same session number appeared under two
  /// different device headings — the sort of thing a reader resolves by assuming
  /// the file is wrong about something else.
  ///
  /// The session id may only travel with a row that belongs to that session, so
  /// an override naming a DIFFERENT unit drops it. An override naming the unit
  /// already being recorded (a reconnect to the live device) keeps it: there the
  /// session really is that row's own.
  void _event(String message, {String? deviceId}) {
    final logs = _logs;
    if (logs == null) return;
    final foreign = deviceId != null && deviceId != _session.deviceId;
    _pending.add(logs.insertLog(
      LogEntry.event(
        message,
        deviceId: deviceId ?? _session.deviceId,
        sessionId: foreign ? null : _session.sessionId,
        appBuild: _appBuild,
      ),
      maxBytes: _settings.logTrimBudget,
    ));
  }

  /// Record that the detail page's one-shot auto-connect (FB-75) did NOT fire,
  /// and which gate refused (FB-82).
  ///
  /// 🔴 The one place the UI may write to the diagnostic log, and it is narrow
  /// on purpose: [_event] stays private because a general "log this" handed to
  /// widgets is how a per-frame `build` starts writing rows. The caller owns
  /// the de-duplication — see `_DeviceDetailPageState._loggedSkips`.
  ///
  /// [deviceId] is the unit whose PAGE this is, which is deliberately not
  /// necessarily the unit in [session]: the interesting case is opening B's
  /// page while A is connected, and filing that line under A would say the
  /// opposite of what happened. [_event]'s override drops the session id for a
  /// foreign unit, which is correct here — no session of B's has begun.
  ///
  /// Deliberately does NOT notify listeners: nothing on screen changes, and
  /// notifying from inside `didChangeDependencies` would mark widgets dirty
  /// during the build phase.
  void noteAutoConnectSkipped(String reason, {String? deviceId}) =>
      _event('detail auto-connect skipped: $reason', deviceId: deviceId);

  /// design 0106 Phase 1 §2.6: the device page's two hand-over lines
  /// (`detail: control needs primary …`, `detail: handoff for control …`),
  /// attributed to the page's unit. Same narrowness as
  /// [noteAutoConnectSkipped]: both fire only on a user's press, never from a
  /// build.
  void noteDetailEvent(String message, {String? deviceId}) =>
      _event(message, deviceId: deviceId);

  /// Build that is RECORDING, stamped on every row.
  ///
  /// Per row, not per export: `diag_log` and `history` accumulate for months
  /// and get trimmed oldest-first, so a version recorded once at the start of a
  /// session would be the first thing deleted. The export preamble only knows
  /// which build pressed "export", which cannot answer the question that
  /// actually comes up — whether a missing register means the hardware does not
  /// send it or that the build which recorded it had a bug.
  ///
  /// Null in tests and on hosts where the plugin channel is unavailable.
  String? _appBuild;

  StreamSubscription<BleLinkState>? _linkSub;
  StreamSubscription<List<DiscoveredDevice>>? _scanSub;
  StreamSubscription<bool>? _scanningSub;
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  StreamSubscription<TelemetrySample>? _telemetrySub;
  StreamSubscription<String>? _diagnosticsSub;
  StreamSubscription<void>? _monitorStopSub;

  /// Forward one [BleService.diagnostics] line to the diagnostic log.
  ///
  /// Always on, deliberately, on the precedent of [_logUnrecognisedDeviceType]:
  /// the raw-packet log is off by default, and a capture that arrives with it
  /// off is precisely the one where these lines are the only account of what
  /// the transport did. The volume is a handful of lines per connection.
  void _onDiagnostic(String line) => _event(line);

  /// Product-class resolver. Reads the class off the wire device-type byte;
  /// holds the user's choice only for unrecognised bytes. It never guesses from
  /// telemetry — all three classes have a wire-verified byte, so the expected
  /// value of guessing is nil while the cost of guessing wrong is offering the
  /// wrong controls.
  final PackClassResolver _packResolver = PackClassResolver();
  ProductClass _packLabel = ProductClass.unknown;

  /// The class stored for [_desiredDeviceId], restored the moment we start
  /// connecting so routing has an answer before the device-type byte can
  /// possibly arrive (FB-43). Deliberately NOT held in [PackClassResolver]:
  /// that resolver resets on every disconnect, and the window this exists to
  /// cover is precisely the connect/disconnect churn of a retrying link.
  /// Cleared only when the target changes or the user disconnects.
  ProductClass _seedClass = ProductClass.unknown;

  /// Where [_seedClass] came from, for the `class-resolve:` diagnostic line.
  /// `none` / `saved` (looked up by id) / `explicit` (passed by
  /// [connectToSaved], which knows the record even when the id rebound).
  String _seedSource = 'none';

  /// When the link last reached `ready`, and whether the class-resolve line has
  /// already been emitted for this connection. Together they time `ready` →
  /// first device-type byte.
  ///
  /// `ready` is the RIGHT zero point and the only defensible one for
  /// [kClassPendingTimeout] / [kClassPendingGrace], because the placeholder is
  /// not mounted before `ready` at all — the dashboard shows the disconnected
  /// state until then. A threshold derived from an earlier anchor (say, from
  /// the user's tap on connect) would fold in connect/retry churn and end up
  /// too large to ever fire.
  ///
  /// It is also NOT the whole of what the user waits through, and this line
  /// must not be read as if it were: on a retrying link the connect phase
  /// dominates the wait by an order of magnitude, and that is a different
  /// problem with a different fix.
  DateTime? _readyAt;
  bool _classResolveLogged = false;

  /// True from `connecting` until the matching `disconnected` has been
  /// accounted for. It is what lets a failed attempt be measured: `_readyAt`
  /// cannot serve, because the attempts worth counting are exactly the ones
  /// that never set it.
  bool _attemptInFlight = false;

  BleLinkState _link = BleLinkState.disconnected;
  List<DiscoveredDevice> _scanResults = const [];
  bool _scanning = false;

  /// The scan in progress was started by [startPresenceScan]. Cleared when
  /// that scan stops. See [isPresenceScanning].
  bool _presenceScan = false;
  BluetoothAdapterState _adapter = BluetoothAdapterState.unknown;

  String? _desiredDeviceId; // device we want to stay connected to
  bool _manualDisconnect = false;

  /// How many times [disconnect] has run in this process. Only ever grows.
  ///
  /// 🔑 A COUNT rather than a read of [_manualDisconnect], because the one
  /// reader — the detail page's FB-75 auto-connect — needs "did the user drop
  /// the link SINCE I OPENED", not "is the flag set". The flag stays set until
  /// the next user connect, so gating on it would stop every later visit to a
  /// saved unit's page from connecting at all, which is FB-75 undone.
  int _manualDisconnects = 0;
  int get manualDisconnectCount => _manualDisconnects;

  Timer? _reconnectTimer;

  /// Deadline on an armed autoConnect (FB-53 / [autoConnectWatchdog]).
  ///
  /// FB-66: this timer is now only the FOREGROUND half of the deadline. It
  /// measures event-loop time, which iOS stops when it suspends the isolate, so
  /// the authority on whether the deadline has passed is [_autoConnectArmedAt]
  /// against the wall clock — see [_checkAutoConnectDeadline].
  Timer? _autoConnectTimer;

  /// Wall-clock instant the armed autoConnect started, or null when not armed.
  ///
  /// FB-66. The watchdog promises the USER 180 seconds; a `Timer` can only
  /// promise 180 seconds of ISOLATE time, and on a backgrounded iPhone those
  /// are different quantities by a measured factor of 1.5 to 23. This stamp is
  /// what makes the promise checkable: every verdict recomputes
  /// `clock.now() - armedAt` instead of trusting when the callback happened to
  /// run.
  ///
  /// CLOCK SOURCE — `package:clock`'s [clock], i.e. the wall clock, chosen over
  /// the two alternatives with eyes open:
  ///
  ///  * `Stopwatch` is monotonic and therefore immune to the user or NTP moving
  ///    the clock, but Dart's is backed by the platform's *uptime* counter,
  ///    which on Darwin does not advance while the device is asleep. That is
  ///    precisely the interval this fix exists to measure, so a monotonic clock
  ///    would reintroduce the same undercount in a quieter form. It is also
  ///    unfakeable, so none of this could be tested.
  ///  * an injected `DateTime Function()` would work but would have to be wired
  ///    through every construction site; [clock] is already substituted by
  ///    `fake_async` AND by `testWidgets`' binding, so the existing suites keep
  ///    exercising the real code path with no harness change.
  ///
  /// The residual risk is a wall-clock JUMP. Backwards: [_checkAutoConnectDeadline]
  /// re-arms for the remainder rather than firing, so the deadline is only ever
  /// extended. Forwards: the verdict lands early — the same outcome the user
  /// would have got by genuinely waiting, i.e. an honest failure plus a
  /// cancelled pending connect, and one tap undoes it. Both are strictly better
  /// than the current failure mode, which is no verdict at all.
  DateTime? _autoConnectArmedAt;

  /// Which device the armed autoConnect is for. The timer used to carry this in
  /// its closure; the resume checkpoint has no closure to read it from.
  String? _autoConnectArmedId;

  /// Set while a LATE verdict is being held back — see [autoConnectThawGrace].
  Timer? _autoConnectGraceTimer;

  /// The arm the PREVIOUS process left behind, from [restoreArm] until it is
  /// reconciled one way or the other. Null at every other moment, including on
  /// every launch that follows an ordinary shutdown.
  ///
  /// 🔴 Not a second kind of armed state. Nothing in the watchdog reads it, it
  /// never becomes `_autoConnectArmedAt`, and it cannot delay or extend a live
  /// deadline — it is a claim about an episode that is already over, held only
  /// long enough to find out whether this launch closes it (design 0060 §3.3).
  AutoConnectArm? _restoredArm;

  /// The unit whose pending connect [_adoptRestoredArm] re-registered, until
  /// any exit of the watchdog ([_cancelAutoConnectWatchdog]: `connected`,
  /// `ready`, a user's connect or disconnect, dispose) or
  /// [_standDownAutoReconnect] withdraws it.
  ///
  /// 🔴 2026-11-18: unlike [_restoredArm] this outlives [coldReconcileGrace] —
  /// the window only bounds the LOG verdict, while the OS-level connect it
  /// re-registered stays in force. Without this, turning 自動重連 off could
  /// not see it, and the battery came back anyway.
  String? _adoptedRestoreId;

  /// The window in which a restored arm may still be absorbed silently.
  Timer? _coldReconcileTimer;

  /// Deadline on the resume liveness probe ([onAppResumed]).
  Timer? _resumeProbeTimer;

  /// True once the watchdog has given up on an armed autoConnect, until the
  /// user asks for something new.
  ///
  /// Giving up means dropping the link, and dropping the link emits
  /// `disconnected` — which is the event that starts the backoff ladder.
  /// Without this flag the act of giving up would immediately start trying
  /// again, which is the opposite of what it was for.
  bool _autoConnectGaveUp = false;

  /// The last connection error AND the unit it belongs to (FB-86).
  ///
  /// 🔴 Written only through [_setError] / [_clearError]. That is not style: the
  /// choice between "this is about the unit" and "this is about the radio" is
  /// made in ONE place there, so a new failure path cannot invent a third
  /// answer, and a code added to [radioLevelErrorCodes] reclassifies every site
  /// at once.
  /// Every live failure, newest last — design 0088 (FB-87 ④).
  ///
  /// 🔴 **One slot per unit, and the radio under the sentinel key `''`.** It was
  /// a single `ConnectionError?` until 2026-08-28, and that is FB-87 ④: dialling
  /// B wiped whatever A had failed with, so a user who tried two units in a row
  /// lost the first one's failure card and its automatic-connect block — a
  /// failure that was still perfectly true.
  ///
  /// 🔑 **The radio lives in the same map on purpose.** [ConnectionError.codeFor]
  /// already knows that a null [ConnectionError.deviceId] answers for every
  /// unit; giving the radio its own field would copy that rule into a second
  /// place, and a rule kept in two places is exactly what produced FB-86. A BLE
  /// id is never the empty string on either platform, so the sentinel cannot
  /// collide with a real one.
  ///
  /// **Insertion order is recency**: [_setError] removes before it inserts, so
  /// `values.last` is the newest entry and no timestamp is needed.
  final Map<String, ConnectionError> _errors = <String, ConnectionError>{};

  /// The key [_errors] files a radio-level error under. See that field.
  static const String _radioSlot = '';

  /// The MAC the SAVED RECORD we were asked to dial says this unit has — the
  /// yardstick [_verifyIdentity] measures the wire's `0x38` against.
  ///
  /// 🔴 design 0068 (C). Null in the two cases where there is nothing to check:
  /// the target has no saved record, or the record has never seen a `0x38` (its
  /// FIRST connect). **This mechanism cannot protect a first connection**, and
  /// that limit is inherent — the yardstick is learned from the wire.
  String? _expectedMac;

  /// The SAVED record's id, when it is not the id we actually dialled.
  ///
  /// Non-null only after an iOS rebind ([connectToSaved]). It is what the user
  /// asked for and what every screen is keyed by, so it is the id a failure has
  /// to be reported under — see [_verifyIdentity] and [ConnectionError].
  String? _requestedDeviceId;

  /// design 0077 R6 — one rebind per connection, matching the one-shot shape
  /// [_identity] already has. Reset wherever [_requestedDeviceId] is set, so a
  /// second attempt on the same link cannot re-enter the transaction.
  bool _rebindAttempted = false;

  /// What the identity check has been able to say about the link in hand.
  ///
  /// One identity REPORT per connection: the check runs on every telemetry
  /// sample (~5 Hz) and the answer cannot change within one link, so
  /// [IdentityVerdict.mismatch] is also the "already reported" latch.
  ///
  /// design 0078 Q4 replaced the `bool _identityMismatch` this used to be. One
  /// field with three states rather than two booleans, deliberately: "verified"
  /// and "mismatched" are answers to the SAME question, and this codebase has
  /// already paid for keeping one piece of state in two places.
  IdentityVerdict _identity = IdentityVerdict.unchecked;

  /// Whether the unit on the other end of this link has been shown to be the
  /// one that was asked for (design 0078 Q4; read by FB-93 / design 0077 Q1).
  ///
  /// 🔑 Read this as three-valued. [IdentityVerdict.unchecked] means the
  /// question could not be answered — a first connect, or a `0x38` that has not
  /// arrived — and MUST NOT be rendered as a negative claim about the unit.
  IdentityVerdict get identityVerdict => _identity;

  /// The last foreign device id this controller refused a frame from, or null
  /// while frames are arriving from the expected link (design 0078 G1).
  ///
  /// Exists only so the diagnostic line is written ONCE per run of foreign
  /// frames instead of at the 5 Hz they arrive at: a 3.2 s teardown window is
  /// ~16 frames, and sixteen identical lines would bury the one fact worth
  /// having.
  String? _foreignFrameFrom;

  bool _wantScan = false; // user asked to scan; re-fire when adapter turns on

  /// A device page is covering whatever asked for the scan ([setDetailVisible]).
  bool _detailVisible = false;
  int _reconnectAttempts = 0;

  /// Cap on consecutive auto-reconnect attempts before giving up (D.4). Without
  /// a cap a stale iOS NSUUID would re-arm forever; capping lets the error
  /// surface within seconds instead of an endless reconnect loop.
  static const int maxReconnectAttempts = 5;

  /// How long an armed OS-level autoConnect may stay pending before this app
  /// stops waiting for it.
  ///
  /// FB-53. [_armAutoConnect] hands a dropped healthy link to CoreBluetooth and
  /// returns; from that moment nothing in this app had a deadline. That was
  /// survivable only by accident — the phantom `disconnected` the plugin
  /// replayed into the fresh subscription tore the pending connect down within
  /// a millisecond, so the bug was also the terminator. With that value now
  /// correctly ignored, an autoConnect to a peripheral that never comes back
  /// would wait forever behind a UI that says "connecting…" and a log that says
  /// nothing at all.
  ///
  /// 180 s, and both constraints are stated rather than tuned. It must be
  /// LONGER than the app-level ladder it is preferred over — 2+4+8+16+30 s = 60 s
  /// — or the seamless path would give up sooner than the path it replaced. And
  /// it must be BOUNDED: "seamless" is a promise about a device that comes back,
  /// not a licence to wait out the afternoon with no way for the user to learn
  /// that nothing is happening. Three minutes is one comfortable order above the
  /// ladder and still inside what somebody will sit through. Adjustable — no
  /// field capture measures how long a real reappearance takes, because until
  /// this fix no armed autoConnect ever survived long enough to be measured.
  /// ⚠️ FB-66: 180 s is what this app WAITS, not what a [Timer] delivers. The
  /// deadline is judged against the wall clock ([_autoConnectArmedAt]) and is
  /// re-checked at every resume, because a suspended isolate cannot notice its
  /// own deadline passing. See [_checkAutoConnectDeadline].
  static const Duration autoConnectWatchdog = Duration(seconds: 180);

  /// How long a LATE verdict waits before it acts (FB-66 acceptance criterion ②).
  ///
  /// A verdict is late when the isolate was frozen across the deadline, and the
  /// thing that thawed it is very often the hand-off ITSELF completing. The
  /// field case this exists to kill is `2026-08-12 10:10:38`: the overdue
  /// callback ran, dropped the link, and the `connected` it was waiting for
  /// arrived **4 ms later** — `link: disconnecting` → `link: connected`
  /// (`sub=502804ms`) → `connection canceled`. The watchdog cancelled the very
  /// reconnection it was armed to protect, after waiting 502 s to do it.
  ///
  /// [_onLinkState] already stands the watchdog down at `connected`, so this
  /// only covers the window where the platform event is in flight and has not
  /// reached the isolate yet — a window no in-process check can see. Two
  /// seconds is far more than the 4 ms observed and far less than the delay
  /// already incurred (263 s / 503 s / 936 s) — it cannot make a late verdict
  /// meaningfully later, and it is not applied at all when the verdict is
  /// punctual ([autoConnectPunctualitySlack]), so the foreground path keeps
  /// firing at exactly 180 s.
  static const Duration autoConnectThawGrace = Duration(seconds: 2);

  /// How much lateness still counts as "the event loop was running".
  ///
  /// Separates the punctual case (fire now, as documented) from the thawed case
  /// (hold for [autoConnectThawGrace]). One second is ordinary timer jitter;
  /// the smallest overshoot ever measured in the field is 83 s.
  static const Duration autoConnectPunctualitySlack = Duration(seconds: 1);

  /// How long a cold start waits before it declares the previous run's armed
  /// autoConnect unconverged (design 0060 §3.3, defence (b)).
  ///
  /// 🔴 This window exists to stop A from libelling B. CoreBluetooth state
  /// restoration hands the connection back AT the launch it caused, so without
  /// a window every single time restoration WORKS the reconciliation would
  /// report that it had not. Reporting is therefore held until either the link
  /// arrives (absorbed silently) or the window closes.
  ///
  /// 10 s, and the anchor is INDIRECT — said plainly because it is the weakest
  /// number in design 0060. FB-67 measured 8 of 9 overdue arms whose
  /// "reconnected" instant coincided with a cold return to within 0.1–2.7 s, so
  /// 2.7 s is the observed upper bound on cold-start → link, and 10 s is an
  /// order above it. That is the same style as [resumeProbeWindow] (5 s against
  /// a measured p50 of 0.34 s). What no capture in hand measures is the
  /// DISTRIBUTION of cold-start → `ready`, because until the `cold-start:` line
  /// shipped there was no record that a launch was cold at all — design 0060 Q4
  /// / Phase 3 R7 is the job of backfilling this value from the field.
  ///
  /// The cost of getting it wrong is bounded on purpose: the owner's 2026-08-13
  /// ruling removed the UI, so a window that is too short costs one extra line
  /// in a diagnostic log, not a false failure card in front of a user.
  static const Duration coldReconcileGrace = Duration(seconds: 10);

  /// Past this age a restored arm is logged and dropped rather than reconciled
  /// (design 0060 §3.2).
  ///
  /// A REASONED value, not a measured one: the longest background window in the
  /// FB-67 capture is 1,192.7 minutes (19.9 h), and 24 h clears it. The point is
  /// not precision, it is that an account of something that happened yesterday
  /// is noise rather than an account — and, with the reconciliation reduced to a
  /// log line, this bound is mostly what stops a phone left in a drawer from
  /// carrying one arm forward indefinitely.
  static const Duration coldReconcileMaxAge = Duration(hours: 24);

  /// Consecutive connections that reached `connected` and left without ever
  /// reaching `ready`. FB-52, design 0031 §3.1.
  ///
  /// [_reconnectAttempts] cannot answer this question and should not be made to.
  /// It counts how many times the AUTO-RECONNECT LOOP has gone round, which is
  /// why [connect] resets it: a fresh manual connect is the user restating their
  /// intent, and the backoff has no business carrying over. But nothing was
  /// counting the thing the user actually experiences — how many times this
  /// device has come up and then failed to say anything.
  ///
  /// `2026.08.03/003` is the whole argument. Fourteen minutes, thirteen
  /// connections, zero `ready`, and `auto-reconnect gave up` appears **zero
  /// times** — because the user tapped connect twelve times, and between any two
  /// taps the loop only ever got to three. The cap was real and never once had
  /// the chance to fire. So this counter is deliberately NOT reset by a manual
  /// connect to the same unit.
  int _setupFailuresSinceReady = 0;

  /// Consecutive attempts that never even reached `connected` — design 0087.
  ///
  /// 🔴 **The sibling of [_setupFailuresSinceReady], and it exists because that
  /// one cannot see this failure at all.** That counter only moves for an
  /// attempt that got to `connected` and then never said `ready`; a connect
  /// that times out eight seconds in never gets that far, so a run of them
  /// leaves it at zero and the FB-52 card never appears (FB-58).
  ///
  /// 🔑 **What was missing was a LATCH, not a string.** `device_unreachable`
  /// already has copy, but the give-up card is gated on `!working`, and
  /// [connect] both clears [_lastError] and sets `isBusy` — so every manual
  /// retry wipes the card the user was about to read. Try, fail, try, fail: the
  /// window it could be seen in barely exists. That is FB-52's own "endless
  /// spinner", relocated to an earlier failure point.
  ///
  /// Cleared in exactly the three places [_setupFailuresSinceReady] is, and by
  /// nothing else — `ready` and switching device, never a fresh attempt.
  int _reachFailuresSinceReady = 0;

  /// Whose run [_setupFailuresSinceReady] is counting.
  ///
  /// The counter belongs to a UNIT, so the question "does a new connect reset
  /// it?" is "is this a different unit?" — and that has to be asked of
  /// something that survives a disconnect. It used to be asked of
  /// [_desiredDeviceId], which [disconnect] sets to null, so every path that
  /// goes out through `disconnect()` and back in through `connect()` compared
  /// the target against null, found them different, and zeroed the run.
  ///
  /// [reconnectCurrent] is exactly such a path, and it is what the give-up
  /// card's "try again" button calls — so design 0031 G3 ("a manual reconnect
  /// to the same unit must not wash the count out") held everywhere EXCEPT on
  /// the button built to be pressed when the count is what put the card there.
  /// Three failures, tap, three more, tap: the give-up card could be dismissed
  /// forever and the run never reach [maxSetupFailures] again.
  ///
  /// Deliberately NOT cleared by [disconnect]: a unit's run of silent
  /// connections is a fact about that unit, and the user cycling the link is
  /// not evidence it has ended. Only `ready` is (see [_onLinkState]).
  String? _setupFailuresDeviceId;

  /// The saved record's id for that run, when a rebind made it differ from
  /// [_setupFailuresDeviceId] (FB-87 ①). Written and cleared in the same breath
  /// as the field above, so the pair cannot drift.
  String? _setupFailuresRequestedId;

  /// Consecutive failed setups before the app stops trying and says so.
  ///
  /// Three, not one. A single `gatt setup failed` happens on healthy hardware —
  /// across the corpus 5 of 51 were rescued by the next attempt — so firing on
  /// the first would cry wolf. Three puts the honest answer in front of the user
  /// inside the first minute, against the forty they actually waited.
  ///
  /// ⚠️ Calibrated on n=51 failures. If a capture ever shows a setup succeeding
  /// on the fourth consecutive try, this number is wrong and should move.
  static const int maxSetupFailures = 3;

  /// How many unreachable attempts in a row before the card latches (0087 §3.2).
  ///
  /// ⚠️ **No data supports any particular number.** FB-58's capture was four
  /// timeouts out of five attempts, so three sits inside it. Matching
  /// [maxSetupFailures] is for explicability rather than evidence: a user
  /// should not have to know which KIND of failure they hit, and both kinds
  /// giving up at the third attempt is the only way that stays true. Changing
  /// it is one constant.
  static const int maxReachFailures = 3;

  /// The failure codes that mean "we never reached the unit" (0087 §3.4).
  ///
  /// ⛔ Deliberately excludes the adapter refusals. Those are about the phone,
  /// not the device, and the card this latch raises tells the user to check
  /// distance and power — advice that is wrong, and unfollowable, when the
  /// radio is the thing that is off.
  static const Set<String> kReachFailureCodes = {
    'device_unreachable',
    'connect_failed',
    'device_stale',
  };

  /// Whether the run currently being counted has stalled, WHOEVER it belongs to.
  ///
  /// 🔴 Private, and that is FB-86's second half. This is the raw predicate; the
  /// three callers below are all inside the controller, where "the run" and "the
  /// unit we are working on" are the same thing by construction — [connect]
  /// writes [_desiredDeviceId] and [_setupFailuresDeviceId] in the same breath
  /// and zeroes the count whenever they would differ. Outside the controller
  /// that guarantee does not hold, which is why nothing outside can ask this.
  bool get _stalledRun => _setupFailuresSinceReady >= maxSetupFailures;

  /// Whether [deviceId] has connected repeatedly without ever coming up.
  ///
  /// The UI uses this to draw a failure that STAYS, and [_scheduleReconnect]
  /// uses it to stop. Spinning for another forty minutes buys nothing: the field
  /// capture ran fourteen and never once recovered on its own.
  ///
  /// 🔴 FB-86 (second half). The unattributed `isSetupStalled` getter this
  /// replaced was the LAST per-unit fact the automatic-connect gate read
  /// globally: `lastError` had just been scoped, and the very next line still
  /// asked "has setup stalled?" without saying whose — so A's stall went on
  /// blocking B's page while B's own stalled card was suppressed by hand. Same
  /// defect, same screen, one line down.
  ///
  /// ⚖️ NO `ConnectionError`-STYLE VALUE TYPE HERE, deliberately. The error
  /// needed one because it had no owner at all; the stall already has
  /// [_setupFailuresDeviceId] — the same field that decides when the count
  /// resets — so a second copy of the owner would be a new source of drift
  /// rather than a fix. There is also no radio-level case to model: a stall is a
  /// fact about a unit, always.
  bool isSetupStalledFor(String? deviceId) =>
      _ownsStallRun(deviceId) && _stalledRun;

  /// Is the run being counted [deviceId]'s?
  ///
  /// FB-87 ①: the run belongs to the unit we DIALLED, and after an iOS rebind
  /// that is not the id the user's screen is keyed by — so the id they asked
  /// for owns it too. Same rule, same reason, as [ConnectionError.requestedId];
  /// the `!= null` guard is there for the same reason as well.
  bool _ownsStallRun(String? deviceId) =>
      _setupFailuresDeviceId == deviceId ||
      (_setupFailuresRequestedId != null &&
          _setupFailuresRequestedId == deviceId);

  /// FB-113 — a ONE-SHOT permission to try the stalled unit once more.
  ///
  /// 🔴 **This is deliberately not a reset of [_setupFailuresSinceReady].**
  /// `connect()` at the `_setupFailuresDeviceId != deviceId` guard explains why
  /// the run's memory survives a manual retry: `2026.08.03/003` ran fourteen
  /// minutes with thirteen connections, zero `ready`, and `auto-reconnect gave
  /// up` **zero times**, because twelve taps kept the count from ever reaching
  /// three. A gate that zeroed the count would reopen exactly that hole, only
  /// with us holding the reset button instead of the user.
  ///
  /// So the two facts are kept apart: the run remembers (cleared only by
  /// `ready` / `forgetDevice` / switching unit), and this says whether we may
  /// spend one more attempt right now. Spending it clears the flag; if that
  /// attempt also comes up silent, `:2445` increments as usual and the stall
  /// stands.
  /// 🔴 **Spent, not "armed".** The first shape of this was a bool set by the
  /// trigger and cleared by the attempt — which deduped nothing, because arming
  /// and spending happen in the same instant. Coming back to the devices page
  /// raises `resumed` AND a scan back to back, so that version fired twice for
  /// one user action. The test `one-shot:` is that bug.
  ///
  /// So the flag records that this stall run has already had its automatic
  /// attempt. It is cleared by:
  ///   - the app going to the background — the next foreground visit is a new
  ///     user moment, and "切出去再回來會自動再試" is what the card now promises;
  ///   - `ready` / `forgetDevice` / switching unit, i.e. wherever the run's own
  ///     memory is cleared, because then there is no run left to have spent.
  ///
  /// ⛔ It is deliberately NOT cleared by a new failure: that would let a
  /// streaming scan (results arrive repeatedly while the page is open) fire an
  /// attempt, count the failure, and immediately qualify for another.
  bool _stallRetrySpent = false;

  /// FB-113 — the app came back to the foreground, or a scan saw the unit.
  ///
  /// ⚠️ **Both triggers are foreground-only, and that is the honest limit of
  /// this feature.** `startScan()` is called by the devices page and by the
  /// disconnected card's button — nothing else — and `setDetailVisible(true)`
  /// actively stops scanning. `UIBackgroundModes = bluetooth-central` in
  /// Info.plist keeps an EXISTING link alive (design 0047); it does not scan.
  /// So this fixes "the app never tries again on its own", NOT "the history has
  /// a hole while the app is in the background". In `2026.09.04/003` the app
  /// was backgrounded for the whole 22-minute gap: this would have saved the
  /// user one tap, not the gap. ⛔ Do not describe FB-113 as reducing data loss.
  void _armStallRetry(String reason) {
    if (!_stalledRun) return;
    if (_stallRetrySpent) return;
    final id = _setupFailuresDeviceId;
    if (id == null) return;
    if (!_settings.autoReconnect) return;
    // The user's own disconnect outranks any evidence we have.
    if (_manualDisconnect) return;
    if (_link != BleLinkState.disconnected) return;
    _stallRetrySpent = true;
    unawaited(_fireStallRetry(id, reason));
  }

  /// Spend the one-shot permission opened by [_armStallRetry].
  ///
  /// The `failures stay` half of the log line is not decoration: it is what
  /// makes the doc-level promise ("the run's memory is untouched") checkable
  /// from a capture, by the reader who was not here when it was written.
  Future<void> _fireStallRetry(String id, String reason) async {
    _event(
        'stall retry armed: reason=$reason '
        '(failures stay $_setupFailuresSinceReady)',
        deviceId: id);
    await connect(id, autoTrigger: 'stall-rearm/$reason');
  }

  /// How many consecutive setups have failed FOR [deviceId] — shown to the user,
  /// so that "we really did try" is a number and not a claim.
  ///
  /// Zero for anyone else, for [isSetupStalledFor]'s reason: the count and the
  /// latch are one pair, and a screen that took the latch from one unit and the
  /// number from another would print "3 attempts" under the wrong name.
  int setupFailuresFor(String? deviceId) =>
      _ownsStallRun(deviceId) ? _setupFailuresSinceReady : 0;

  /// Has [deviceId] failed to be reached [maxReachFailures] times running?
  ///
  /// Shares [_ownsStallRun] with the setup latch on purpose (0087 §3.1): both
  /// counters describe the same run of the same unit, and a second ownership
  /// pair would be a second thing that can drift — which is the whole of what
  /// FB-87 ① cost.
  bool isUnreachableRunFor(String? deviceId) =>
      _ownsStallRun(deviceId) && _reachFailuresSinceReady >= maxReachFailures;

  /// The count behind [isUnreachableRunFor], zero for anyone else.
  int reachFailuresFor(String? deviceId) =>
      _ownsStallRun(deviceId) ? _reachFailuresSinceReady : 0;

  /// design 0087 — the dashboard's own empty state has no unit to scope by.
  /// Same exemption, same reason, as [setupFailuresUnattributed].
  bool get isUnreachableRunUnattributed =>
      _reachFailuresSinceReady >= maxReachFailures;

  int get reachFailuresUnattributed => _reachFailuresSinceReady;

  /// The stall latch and its count, for a caller that is about NO unit.
  ///
  /// ⛔ THE ESCAPE HATCH, on [lastErrorUnattributed]'s terms and pinned by the
  /// same allowlist in `last_error_attribution_test.dart`. One legitimate
  /// caller: the dashboard's disconnected placeholder, which is the empty state
  /// of the app rather than a page about a unit, and therefore has no id to
  /// pass. Anything drawn PER UNIT must use [isSetupStalledFor].
  bool get isSetupStalledUnattributed => _stalledRun;

  /// The count that goes with [isSetupStalledUnattributed], same terms.
  int get setupFailuresUnattributed => _setupFailuresSinceReady;

  /// True once this attempt got as far as `connected`. Distinguishes a setup
  /// that failed from a connect that never landed — the latter is already
  /// handled by [maxReconnectAttempts] and must not be counted twice.
  bool _reachedConnected = false;

  /// True when the drop currently in progress is one WE asked the platform for.
  ///
  /// FB-72: [_setupFailuresSinceReady] used to count any attempt that reached
  /// `connected` and left without `ready`, WHOEVER ended it — and the app ends
  /// a great many of them itself. [BleService.connect] opens with
  /// `await disconnect()`, so a second tap on the connect button tears the
  /// first attempt down before it can finish its GATT setup. Three quick taps
  /// therefore reached [maxSetupFailures] on their own, and the give-up card
  /// appeared for a unit that was fine: in `2026.08.13/007` the very next
  /// session came up `ready`, and in `2026.08.14/001` half of a
  /// `gatt setup stalled: 3`/`4` pair was made of taps rather than of faults.
  ///
  /// [BleLinkState.disconnecting] is the marker because it is emitted from
  /// exactly one place — [BleService.disconnect] — and nothing else in the app
  /// can produce it. Every drop we did NOT ask for (a discovery that timed out,
  /// a peripheral that went away, a radio that dropped the link) arrives as a
  /// bare `disconnected` out of the teardown path, so a real stall still
  /// counts. That is the FB-51/FB-52 exit, and it is deliberately untouched.
  ///
  /// Scoped to one attempt: set at `disconnecting`, read once at
  /// `disconnected`, and cleared at both — plus at `connecting`, so a new
  /// attempt can never inherit the previous one's excuse.
  bool _selfInitiatedDrop = false;

  // ---- exposed state ----------------------------------------------------

  /// Underlying link lifecycle.
  BleLinkState get linkState => _link;

  /// True once notify is enabled + keep-alive is running (telemetry flowing).
  bool get isOnline => _link == BleLinkState.ready;

  /// Whether any link has live telemetry — the primary, or (design 0103) a
  /// secondary.
  ///
  /// 2026.11.19/004: two units adopted as secondaries within 2 s of a cold
  /// start, so no primary link at all — a state design 0103 allows, and the
  /// monitor already counted. The status pill and the screen wakelock read
  /// [isOnline] alone, so the pill said OFFLINE and the screen slept while
  /// both units were streaming. Anything that means "connected to something"
  /// reads this; [isOnline] stays "the primary link is ready".
  bool get isAnyOnline => isOnline || (_multiLink?.onlineCount ?? 0) > 0;

  /// Whether the screen should be held on right now: a live link (any, see
  /// [isAnyOnline]) and the user's 螢幕保持亮著 setting.
  bool get keepsScreenAwake => isAnyOnline && _settings.keepScreenAwake;

  /// [MultiLinkController.onlineCount] > 0 as the last
  /// [refreshMultiLinkMonitor] saw it — the edge that re-evaluates the
  /// wakelock and tells the pill (2026.11.19/004). An edge, because that call
  /// also arrives with every secondary sample.
  bool _secondaryOnline = false;

  /// Whether [deviceId] has live telemetry right now — the primary link, or
  /// (design 0103) one of the multi-link experiment's secondary links.
  ///
  /// With no experiment bound this is exactly the expression the home tiles
  /// used to spell out (`isOnline && connectedDeviceId == id`, design 0046 §8
  /// seam 1).
  bool isOnlineFor(String deviceId) =>
      (isOnline && connectedDeviceId == deviceId) ||
      (_multiLink?.isOnlineFor(deviceId) ?? false);

  /// The multi-link experiment (design 0103), or null — always null unless the
  /// build was made with `--dart-define=OSB_MULTILINK=true`.
  MultiLinkController? get multiLink => _multiLink;
  MultiLinkController? _multiLink;

  /// Wired once by the composition root, in a multi-link build only.
  void bindMultiLink(MultiLinkController controller) => _multiLink = controller;

  /// Re-evaluate the monitor and its reading line after a secondary link
  /// changed (design 0103) — and, when secondaries go from none live to some
  /// or back, the wakelock and every listener (the status pill reads
  /// [isAnyOnline], 2026.11.19/004). Called by [MultiLinkController].
  void refreshMultiLinkMonitor(TelemetrySample? latest) {
    _updateMonitor();
    if (latest != null) _updateNotificationBody(latest);
    final secondaryOnline = (_multiLink?.onlineCount ?? 0) > 0;
    if (secondaryOnline != _secondaryOnline) {
      _secondaryOnline = secondaryOnline;
      _updateWakelock();
      notifyListeners();
    }
  }

  /// True while connecting / discovering / disconnecting (UI shows a spinner).
  bool get isBusy =>
      _link == BleLinkState.connecting ||
      _link == BleLinkState.connected ||
      _link == BleLinkState.disconnecting;

  /// True when fully disconnected (dashboard shows the empty state).
  bool get isDisconnected => _link == BleLinkState.disconnected;

  /// True while an auto-reconnect attempt is SCHEDULED but not yet running —
  /// i.e. during the backoff wait between two tries.
  ///
  /// This is the gap [isBusy] cannot see. Between attempts the link really is
  /// `disconnected`, so `isBusy` is false, and a UI driven by it alone shows a
  /// spinner that stops and restarts every couple of seconds. Field logs put
  /// that gap at 2 s on the first retry and doubling from there
  /// ([reconnectBackoff]), and a capture that spent 15.7 s of a 16.2 s wait in
  /// exactly this state is what prompted exposing it: the app was working the
  /// whole time and did not look like it.
  ///
  /// Pair with [reconnectAttempts] to say WHICH attempt is pending.
  bool get isRetrying => _reconnectTimer?.isActive ?? false;

  /// How many auto-reconnect attempts have been started for the current target
  /// (0 once a link goes healthy, or after a fresh manual connect). Capped at
  /// [maxReconnectAttempts].
  int get reconnectAttempts => _reconnectAttempts;

  /// True while an armed iOS autoConnect hand-off is still outstanding.
  ///
  /// This is the gap [isBusy] and [isRetrying] BOTH miss, and it is the widest
  /// one on this screen. The hand-off is the OS's, not ours: the link really is
  /// `disconnected` (so `isBusy` is false) and no retry timer of ours is
  /// pending (so `isRetrying` is false), for the whole of
  /// [autoConnectWatchdog]. The copy therefore fell through to the idle
  /// branch — "No device connected", the same words shown when nothing is
  /// happening at all. That is the exact complaint FB-53 fixed for the backoff
  /// ladder; this is the same hole, one path over.
  ///
  /// Field evidence (`2026.08.13/006`, FB-20's 2026-08-13 re-report): the link
  /// dropped at 21:42:54, the arm expired on time at 21:45:55, and the user
  /// exported a diagnostic capture 11 s later — three minutes of a screen that
  /// said nothing was going on, ending just before the failure card would have
  /// appeared.
  ///
  /// ⚠️ Deliberately a BOOL, not an elapsed count. Nothing calls
  /// `notifyListeners` during the wait, so a live counter would need a 1 s
  /// ticker and would sit there frozen without one — a wrong number is worse
  /// than none. The copy states the DEADLINE ([autoConnectWatchdog]) instead,
  /// which is the part the user is actually missing.
  bool get isAutoConnectArmed => _autoConnectArmedAt != null;

  /// Deduped, RSSI-sorted scan results (vendor-service filtered).
  List<DiscoveredDevice> get scanResults => _scanResults;

  /// True while a scan is in progress.
  bool get isScanning => _scanning;

  /// True while a scan started by [startPresenceScan] is still running.
  ///
  /// 2026.11.19/007: the multi-link controller adopts nothing while this is
  /// true. Every link's `connect()` stops the system-wide scan first
  /// (`BleService.connect`), so adopting the first unit a presence scan finds
  /// ended that scan 50–105 ms in, before a second unit of the same car had
  /// been heard — and the next presence scan is a minute away.
  bool get isPresenceScanning => _presenceScan && _scanning;

  /// True while the app is backgrounded (the same tracker the keep-alive
  /// pacing gate reads).
  bool get inBackground => _bgWindow.inBackground;

  /// True while a per-device page is on screen ([setDetailVisible]).
  bool get detailVisible => _detailVisible;

  /// A short scan on behalf of the multi-link experiment (design 0103,
  /// 2026.11.12/004): it only needs to learn which saved units are in range.
  ///
  /// Not [startScan]: that records the devices tab WANTING a scan
  /// (`_wantScan`), which would restart a 15 s scan whenever a device page
  /// closes, and it surfaces failures as user-facing errors. This one does
  /// neither — it skips rather than fails, and leaves no intent behind. The
  /// results still arrive on [scanResults] and the roster is still logged.
  Future<void> startPresenceScan(
      {Duration timeout = const Duration(seconds: 4)}) async {
    if (_scanning || _detailVisible || !isAdapterOn) {
      // 2026.11.20/004: a skip used to be silent, and the caller had already
      // counted the scan as done.
      _event('presence scan skipped: '
          '${_scanning ? 'scanning' : _detailVisible ? 'detail' : 'adapter=${_adapter.name}'}');
      return;
    }
    _event('scan start (multilink presence)');
    _presenceScan = true;
    try {
      await _ble.startScan(timeout: timeout);
    } catch (e) {
      _presenceScan = false;
      _event('presence scan failed: $e');
    }
  }

  /// Bluetooth radio state.
  BluetoothAdapterState get adapterState => _adapter;

  /// True if the radio is on.
  bool get isAdapterOn => _adapter == BluetoothAdapterState.on;

  /// True when BLE is unavailable because the OS-level Bluetooth *permission*
  /// was denied (iOS `CBManagerAuthorization` / Android revoke), as opposed to
  /// the radio merely being switched off. Drives the D.2 distinction: this case
  /// needs a "go to Settings" deep-link, NOT a "turn on Bluetooth" prompt.
  bool get isAdapterUnauthorized =>
      _adapter == BluetoothAdapterState.unauthorized;

  /// True when the radio state is KNOWN to make Bluetooth unusable — what the
  /// devices page's "Bluetooth is off / not allowed" banner is shown for
  /// (2026-12-24 review, DEVHIST-06).
  ///
  /// [adapterBlocksConnect]'s two states, plus `unavailable` (no usable
  /// Bluetooth hardware), which is just as final. ⛔ Not `!isAdapterOn`: the
  /// state starts at `unknown`, and iOS reports `unknown` for a few hundred ms
  /// before `poweredOn` (see [adapterBlocksConnect]); reading that as "off"
  /// flashed the banner on every cold start. `turningOn` is the same.
  bool get isAdapterUnusable =>
      adapterBlocksConnect(_adapter) ||
      _adapter == BluetoothAdapterState.unavailable;

  /// Remote id of the connected/connecting device, or null.
  String? get connectedDeviceId => _ble.connectedDeviceId ?? _desiredDeviceId;

  /// Advertised name of the connected device (e.g. "RCE-SCAP_II"), or ''.
  String get connectedDeviceName => _ble.connectedDeviceName;

  String? _liveMac;

  /// The device's OWN BLE address, as reported by `0x38` on this link — or null
  /// until it has said so (design 0055 §7 Q2).
  ///
  /// 🔴 This belongs to the CONNECTED device, and it is a lie about any other
  /// one. Callers must gate it on `connectedDeviceId == <the unit they are
  /// drawing>`; the same rule as every other live reading, and the same rule
  /// FB-41/FB-42 were about. It is cleared on disconnect for that reason rather
  /// than kept as a "last known" — a stale MAC under a fresh unit's name is
  /// precisely the class of mistake this project keeps paying for.
  ///
  /// Why the wire and not the platform id: on Android those are the same string
  /// anyway, and on iOS the platform id is an install-scoped NSUUID, so `0x38`
  /// is the ONLY route to a real MAC there.
  ///
  /// 🔴 CLEAN-ROOM: raw, in memory, for display on this device only. Nothing
  /// exports it — the export path hashes the MAC (design 0027 §3.1).
  String? get liveMac => _liveMac;

  /// The last connection error, IF it is a fact about [deviceId] (cleared on a
  /// successful connect).
  ///
  /// 🔴 FB-86. The unattributed `lastError` getter this replaced is GONE, on
  /// purpose: it was a live reading of whichever unit the controller last worked
  /// on, and three consumers each decided for themselves whether to gate it —
  /// until the one added last did not, and A's failure silently blocked B's page
  /// from connecting. Naming the unit is now the only way to ask, so a consumer
  /// written tomorrow cannot forget to; passing the id it is already drawing is
  /// the whole of the discipline.
  ///
  /// A radio-level code (`bluetooth_off` and friends — [radioLevelErrorCodes])
  /// comes back for ANY id, because it is true of any id. See [ConnectionError].
  String? lastErrorFor(String? deviceId) {
    // Newest first, and that ordering is load-bearing: one unit can accumulate
    // `device_unreachable` and then `connect_failed`, and the screen has to
    // show what happened LAST, not what happened first.
    // design 0097: a demo unit needs no radio, so "Bluetooth is off" is not an
    // error OF it — without this, a reviewer with Bluetooth off would see the
    // demo refuse to open (the scan sets the radio slot, and every unit reads
    // it).
    final demo = isDemoDeviceId(deviceId);
    for (final e in _errors.values.toList().reversed) {
      if (demo && e.deviceId == null) continue;
      final code = e.codeFor(deviceId);
      if (code != null) return code;
    }
    return null;
  }

  /// The last error whatever unit it belongs to.
  ///
  /// ⛔ THE ESCAPE HATCH, and it is deliberately unpleasant to type. It is
  /// legitimate for exactly two kinds of caller, both of which are about "the
  /// attempt the app just made" rather than about a unit on screen:
  ///
  ///   * the device list's snackbar, which reports the connect the user just
  ///     asked for — and whose target may have been REBOUND to another id
  ///     (`connectToSaved`), so the id the caller knows is not the id the error
  ///     was filed under;
  ///   * the dashboard's disconnected placeholder, which is not about a unit at
  ///     all: it is the empty state of the app, and the only failure it can
  ///     report is the last one there was.
  ///
  /// Anything drawn PER UNIT must use [lastErrorFor]. `last_error_attribution
  /// _test.dart` pins the call sites of this getter to those two files and goes
  /// red on a third, which is the guard FB-86 did not have.
  String? get lastErrorUnattributed =>
      _errors.isEmpty ? null : _errors.values.last.code;

  /// Record a failure against the unit it happened to — or against none, when
  /// the code says it is about the radio ([radioLevelErrorCodes]).
  ///
  /// 🔴 The classification is BY CODE, not by call site, and it has to be: three
  /// of the sites below hand the classifier a platform exception that may come
  /// back either way (`connectFailureError` returns `bluetooth_off` for a radio
  /// that went down mid-connect and `device_unreachable` for a unit that never
  /// answered), so a site cannot know which kind it is producing.
  void _setError(String code, {String? deviceId, String? requestedId}) {
    final radio = radioLevelErrorCodes.contains(code);
    final err = ConnectionError(
      code,
      deviceId: radio ? null : deviceId,
      // FB-87 ①: only for a unit-level failure, and only when the two ids
      // actually differ. A radio-level code already answers for everyone, so a
      // second id would be noise.
      requestedId: radio || requestedId == deviceId ? null : requestedId,
    );
    // design 0088 — remove before insert so the map's order stays newest-last.
    // A plain `[]=` on an existing key keeps the ORIGINAL position, which would
    // make `lastErrorUnattributed` report a stale entry as the most recent.
    final key = err.deviceId ?? _radioSlot;
    _errors.remove(key);
    _errors[key] = err;
  }

  /// Forget the failure entirely — for every unit.
  ///
  /// ⛔ SUPERSEDED REASONING, kept because it was wrong in an instructive way
  /// (FB-87 ③, ruled 2026-08-17): *"every clear site is an event that makes the
  /// old error stale whoever it belonged to (a fresh connect, a `ready`, a scan
  /// that worked)"*. That is false for the connect site and provably so —
  /// connecting to B does not make A's failure stale, and because this clear is
  /// global it erases A's failure card and unblocks A's automatic connect. It is
  /// FB-86's cross-device leak with the sign flipped: instead of another unit's
  /// failure BLOCKING this page, another unit's connect SILENTLY FORGETS this
  /// one's.
  ///
  /// 🔑 The behaviour is unchanged all the same, and deliberately: the fix is
  /// not a narrower clear, it is failure state that can hold more than one unit
  /// at a time (FB-87 ④). Narrowing the clear without that would leave errors
  /// from long-dead attempts alive in a single slot with no event able to reach
  /// them. Recorded here so the next reader does not re-derive the old
  /// justification and conclude there is nothing to fix.
  /// Forget [deviceId]'s failure — design 0088 §3, FB-87 ④.
  ///
  /// 🔴 **Only that unit's, and never the radio's.** The events that make a
  /// unit-level failure stop being true (this unit is being retried, came up,
  /// or was deleted) say nothing about the adapter, and clearing the radio
  /// entry here would erase a `bluetooth_off` that is still the reason nothing
  /// can connect.
  ///
  /// Matches through [ConnectionError.codeFor] rather than on the key, so an
  /// error filed under a dialled id is still found by the saved id the user's
  /// screen is keyed by (FB-87 ①).
  bool _clearErrorFor(String? deviceId) {
    if (deviceId == null) return false;
    final gone = <String>[
      for (final entry in _errors.entries)
        if (entry.key != _radioSlot && entry.value.codeFor(deviceId) != null)
          entry.key,
    ];
    for (final k in gone) {
      _errors.remove(k);
    }
    return gone.isNotEmpty;
  }

  /// Forget the radio-level failure — design 0088 §3.
  ///
  /// ⚠️ **A successful scan is the ONLY thing that proves the adapter works,
  /// and it proves nothing about any unit.** Using it to clear device errors is
  /// how the FB-52 / FB-58 latches would get washed away by an unrelated scan.
  bool _clearRadioError() => _errors.remove(_radioSlot) != null;

  /// Forget everything this controller remembers about [deviceId]'s failures.
  ///
  /// 🔴 FB-87 ② (ruled 2026-08-17, "照你的"). Called when a saved record is
  /// DELETED. Until this existed the controller was never told, so the error and
  /// the stall latch outlived the record they were about: the dashboard's
  /// disconnected placeholder reads the unattributed accessors and would go on
  /// reporting a failure for a device that no longer appears anywhere in the
  /// app, until some unrelated connect happened to clear it.
  ///
  /// ⚠️ Deliberately NOT what a manual disconnect does. A user who unplugs from
  /// a unit has not said the unit is fine, and the failure card they are looking
  /// at has a retry button on it; a user who deletes the record has said they do
  /// not want to hear about it again.
  void forgetDevice(String deviceId) {
    var changed = false;
    // design 0088: this unit's entries only. Before the map this had to test
    // `_lastError` first because the clear it called was global — the test is
    // now inside `_clearErrorFor`, and the radio entry is untouched by
    // construction.
    if (_clearErrorFor(deviceId)) changed = true;
    if (_ownsStallRun(deviceId)) {
      _setupFailuresSinceReady = 0;
      _reachFailuresSinceReady = 0; // design 0087 — same run, same clearing point
      _stallRetrySpent = false; // FB-113 — no run left to have spent
      _setupFailuresDeviceId = null;
      _setupFailuresRequestedId = null;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Saved devices for the quick-select list (delegates to [DeviceController]).
  List<SavedDevice> get savedDevices => _devices?.devices ?? const [];

  // ---- product class / cosmetic pack label ----

  /// The DETERMINISTIC routing class: the device-type byte when we have it,
  /// else [_seedClass] — the class already stored for the device we are
  /// connecting to. Still the ONLY class allowed to pick a layout — the standing
  /// invariant is that a layout may be chosen by wire-derived facts and by
  /// nothing else — and the SINGLE source of truth shared by routing
  /// ([DashboardRouter]), persistence ([_recomputePackLabel]) and capability
  /// gating ([capabilities]).
  ///
  /// FB-43: the seed was added because the byte cannot arrive before the link is
  /// up, so a saved power bank was routed to the pack layout for the whole
  /// connect — 10 s in the 2026-07-31 report, where a stale iOS NSUUID burned 8 s
  /// before the retry that worked. The invariant survives because the seed is
  /// itself wire-derived: [setPackLabelOverride] is the only other writer of a
  /// stored class and its picker offers pack classes ONLY, so a stored
  /// [ProductClass.powerBank] can have come from nowhere but a 0x22 byte. A user
  /// GUESS therefore still cannot pick a layout — that is why the seed is kept
  /// here and not folded into [PackClassResolver.label], which does include the
  /// guess.
  ProductClass get resolvedClass {
    final fromWire = _packResolver.deviceClass;
    if (fromWire != ProductClass.unknown) return fromWire;
    return _seedClass;
  }

  /// True only for a confirmed power bank (device-type 0x22, or a stored class
  /// that can only have come from one) — the sole deterministic routing signal.
  bool get isPowerBank => resolvedClass.isPowerBank;

  /// What the dashboard should draw. Supersedes reading
  /// [isPowerBank] as a bool: that collapsed "we do not know yet" into "pack",
  /// so a power bank's single-cell voltage was rendered as a 12 V pack
  /// terminal voltage for as long as the class stayed unknown.
  RoutingDecision get routing {
    final d = RoutingDecision.from(
      resolved: resolvedClass,
      sawDeviceType: _packResolver.sawDeviceType,
    );
    // 🔴 The「仍要顯示讀數（未分類）」override was REMOVED 2026-08-08
    // (design 0050 D3), along with the button that set it.
    //
    // It turned a PENDING link — no device-type byte at all — into
    // `RoutingDecision.unclassified`, which then drew the pack shell. Its own
    // comment argued it was "not a class assertion" because it named no class.
    // That was true about the code and false about the screen: the shell it
    // landed on carried a voltage gauge, a numbers grid and per-cell bars,
    // which asserts a pack as plainly as naming one would. FB-43 is what that
    // looks like when the unit is a power bank.
    //
    // What remains is the wire byte, and waiting for it.
    return d;
  }

  /// How long the class has been [RoutingDecision.pending], or null when it is
  /// not pending. The placeholder uses this both to suppress itself on a fast
  /// resolve and to escalate once it is clear the byte is not coming.
  Duration? get pendingFor {
    if (!routing.isPending) return null;
    final since = _readyAt;
    if (since == null) return null;
    return DateTime.now().difference(since);
  }

  /// How long the link has been [isOnline] (ready), or null when offline.
  ///
  /// Unlike [pendingFor] this holds for a unit whose class is already resolved —
  /// the energy-path row (design 0035 §4.6) uses it to say "connected N s" while
  /// a power bank's first `0x4B` is still on its way (up to ~10 s per connect),
  /// which must read differently from a decoded reading of zero.
  Duration? get onlineFor {
    final since = _readyAt;
    if (since == null) return null;
    return DateTime.now().difference(since);
  }

  /// Consecutive keep-alive write failures currently outstanding, 0 when the
  /// write path is healthy.
  ///
  /// This is the honest explanation for a class that never resolves. `0x10`
  /// comes back in response to the 1 Hz `#` poll (PROTOCOL.md §2); if the poll
  /// cannot be written, the answer never comes — while notifications already
  /// subscribed keep streaming, so the link looks fine and the dashboard fills
  /// with numbers (PROTOCOL.md §10.2). [BleService] has tracked this all along
  /// and only ever wrote it to the diagnostic log; this getter is what finally
  /// hands it to the UI.
  int get keepAliveFailures => _ble.keepAliveFailures;

  /// Apply [BleService.connectionPriority] to every live link now — the
  /// primary and, in a multi-link build, each secondary.
  Future<void> applyConnectionPriorityNow() async {
    await _ble.applyConnectionPriorityNow();
    await _multiLink?.applyConnectionPriorityNow();
  }

  /// Per-class capabilities that gate the pack dashboard controls (檢測電容 /
  /// 解除斷電 / 防盜).
  ///
  /// This is GATING — soft: show or hide a button — and never routing, which is
  /// hard: pick a layout. The two are deliberately held to different standards
  /// of evidence, because they fail differently: every control gated here is
  /// read-only or auth-gated, so gating the wrong set merely shows or hides a
  /// button, whereas routing the wrong way puts a power bank's single-cell
  /// voltage on a 12 V pack gauge.
  ///
  /// All three classes come off the wire, so [packLabel] is
  /// the single input: a recognised byte gates directly, a user's choice gates
  /// an unrecognised unit, and a still-unclassified unit keeps the bounded
  /// [DeviceCapabilities.unknown] fallback (union of pack controls except
  /// anti-theft).
  DeviceCapabilities get capabilities {
    final cls = _packLabel;
    if (cls == ProductClass.unknown) return DeviceCapabilities.unknown;
    return DeviceCapabilities.fromClass(cls);
  }

  /// The unit's class: wire device-type when recognised, else the user's choice,
  /// else [ProductClass.unknown] ("unclassified").
  ProductClass get packLabel => _packLabel;

  /// True when we have no class at all and the UI should ask the user.
  /// A unit whose device-type byte we recognise is NEVER unclassified.
  bool get isUnclassified =>
      isOnline && _packLabel == ProductClass.unknown;

  /// The class whose DISPLAY MODULES are in force on screen right now (design
  /// 0034). Not a fourth class signal — a projection of the two that exist.
  ///
  /// A confirmed power bank is drawn by [PowerBankView], so it answers
  /// [ProductClass.powerBank] regardless of the cosmetic label. Everything else
  /// is drawn by the pack shell, which resolves a stray `powerBank` LABEL to
  /// the unclassified module set (see `DisplayModules.forPackShell`), and this
  /// getter reports the same thing the shell will draw rather than the raw
  /// label — otherwise the export preamble would name a set that is not on the
  /// screen it is describing.
  ProductClass get displayClass {
    if (isPowerBank) return ProductClass.powerBank;
    return _packLabel == ProductClass.powerBank
        ? ProductClass.unknown
        : _packLabel;
  }

  /// The stored layout of the unit currently connected (design 0034 Q3).
  ///
  /// [DisplayLayout.defaults] when nothing is connected, when the unit is not
  /// in the saved list, or when the stored value cannot be parsed — all three
  /// draw today's screen, so the dashboard has one path, not four.
  ///
  /// Reads through [DeviceController] and does NOT notify on its own: the
  /// writer is that controller, and a widget that must repaint when the layout
  /// changes watches it directly. Duplicating the value here would give the two
  /// notifiers a chance to disagree.
  DisplayLayout get displayLayout =>
      _devices?.layoutFor(connectedDeviceId) ?? DisplayLayout.defaults;

  /// Record an app foreground/background transition (`resumed`, `paused`, …).
  ///
  /// Written through the same attributed path as link events, so a stall reads
  /// straight off the log: `app paused` … gap … `app resumed`. Diagnosing the
  /// 2026-07-27 reports otherwise meant reconstructing that from a hole in the
  /// per-minute frame counts and the 2× backlog burst on resume.
  ///
  /// Also feeds the `bg-window:` instrument (design 0047 Phase 0): one line at
  /// each foreground/background edge, stamping the link state the app carried
  /// into the window and how long the window lasted. The link snapshot reads
  /// [_link] — state this controller already holds — so the instrument adds no
  /// query and cannot change behaviour.
  void logAppLifecycle(String state) {
    _event('app $state');
    final wasBackground = _bgWindow.inBackground;
    // FB-113 (A). After the note, so the log reads in the order things
    // happened; before the keep-alive re-pacing, which is about a LIVE link and
    // has nothing to say about a stalled one.
    if (state == 'resumed') {
      _armStallRetry('resumed');
    } else {
      // Going away is what makes the next return a new moment.
      _stallRetrySpent = false;
    }
    final line = _bgWindow.onLifecycle(state,
        link: BackgroundWindowTracker.linkToken(_link), now: DateTime.now());
    if (line != null) _event(line);
    // Phase 1: the bg-window edge is also the keep-alive pacing edge — enter
    // hands the keep-alive to the notify path (iOS only, see the gate), exit
    // hands it back to the timer. AFTER the tracker so both read one state.
    _updateKeepAlivePacing();
    // 2026.11.20/004: [inBackground] is read by listeners (the multi-link
    // presence scan waits for the foreground), so its edge is a change.
    if (_bgWindow.inBackground != wasBackground) notifyListeners();
  }

  /// Foreground/background window pairing for the `bg-window:` lines.
  final BackgroundWindowTracker _bgWindow = BackgroundWindowTracker();

  /// How long the resume probe waits for telemetry before giving up on a link.
  ///
  /// 5 s against a measured p50 of 0.29 s (Android) / 0.34 s (iOS) from
  /// `app resumed` to the next inbound frame across the whole corpus — a
  /// healthy link answers an order of magnitude inside this. It is deliberately
  /// generous rather than tight: the cost of waiting is a few stale seconds,
  /// the cost of firing early is dropping a link that was about to answer.
  ///
  /// Compare the tail this exists to cut: p90 240 s, max 14.5 h (design 0039
  /// §1.3). Reconnecting takes seconds; waiting out that tail does not.
  static const Duration resumeProbeWindow = Duration(seconds: 5);

  /// The app came back to the foreground — find out whether the link survived.
  ///
  /// A suspension that ends in the OS reclaiming the link produces NO
  /// disconnect event, so on resume `ready` is a claim, not a fact. Ask, then
  /// hold the answer to a deadline.
  ///
  /// 🔑 The test is "did ANY telemetry arrive inside the window", NOT "is the
  /// rate back to normal". Thawing flushes a backlog all at once
  /// (`ble_service.dart`'s keep-alive re-entrancy note records both directions
  /// stalling for minutes and then resuming together), so a rate-based test
  /// would misread recovery as failure and tear down a link that is coming
  /// back. That is the same trap design 0038 §1.3 rejected the liveness
  /// watchdog for; do not reintroduce it here.
  /// [window] is injectable for the same reason `TelemetryController`'s stall
  /// threshold is: the policy is the thing worth testing, and a deadline that
  /// takes five real seconds to exercise is a deadline nobody tests.
  void onAppResumed({Duration? window}) {
    _resumeProbeTimer?.cancel();
    _resumeProbeTimer = null;
    // FB-66: BEFORE the `isOnline` gate, and deliberately so. Everything below
    // this line is about a link that survived; an armed autoConnect is a link
    // that has not come back, which `isOnline` reports as "nothing to do here".
    // That gate is why the app could sleep through its own deadline: resume is
    // the moment the isolate is guaranteed to run again, and it was the one
    // moment the watchdog could not use.
    _checkAutoConnectDeadline('resume');
    if (!isOnline) return;
    unawaited(_ble.pokeKeepAlive().catchError((Object _) {}));
    _resumeProbeTimer =
        Timer(window ?? resumeProbeWindow, _onResumeProbeExpired);
  }

  void _onResumeProbeExpired() {
    _resumeProbeTimer = null;
    if (!isOnline) return;
    _event('resume probe: no telemetry within '
        '${resumeProbeWindow.inSeconds}s of resuming — dropping a link the OS '
        'may already have taken');
    // `_ble.disconnect()`, NOT this controller's `disconnect()`: the latter
    // sets `_manualDisconnect` and clears `_desiredDeviceId`, which would
    // suppress the very reconnect this exists to trigger. Same reasoning, and
    // the same call, as `_onAutoConnectExpired`.
    unawaited(_ble.disconnect().catchError((Object _) {}));
  }

  /// The user's explicit class choice for a unit whose device-type byte we do
  /// not recognise. Pass null to clear it. Ignored (harmlessly) when the wire
  /// byte is recognised — that always wins.
  void setPackLabelOverride(ProductClass? label) {
    _packResolver.setOverride(label);
    _recomputePackLabel();
    // The choice persists exactly as it did when the write still lived inside
    // [_recomputePackLabel] — moving that write out must not quietly drop the
    // one caller that was not a telemetry sample.
    final id = _ble.connectedDeviceId;
    if (id != null) _persistProductClass(id);
  }

  // ---- permissions / adapter -------------------------------------------

  /// Request BLE runtime permissions. Returns true when scan+connect allowed.
  Future<bool> ensurePermissions() => _ble.ensurePermissions();

  /// Query the adapter state directly (true if the radio is on).
  Future<bool> checkAdapterOn() => _ble.isAdapterOn();

  /// Deep-link to the OS app-settings page so the user can grant Bluetooth
  /// permission (D.2 — only meaningful when [isAdapterUnauthorized]).
  Future<void> openBluetoothSettings() async {
    await _ble.openBluetoothSettings();
  }

  // ---- scanning ---------------------------------------------------------

  /// Start a vendor-service-filtered scan after ensuring permissions.
  ///
  /// D.1/D.2: a failed startScan (adapter off / unauthorized) is surfaced as a
  /// real error via [lastError] instead of being swallowed, distinguishing the
  /// `bluetooth_unauthorized` (needs Settings deep-link) and `bluetooth_off`
  /// (needs the radio toggled) cases.
  Future<void> startScan(
      {Duration timeout = const Duration(seconds: 15)}) async {
    debugPrint('OSB scan: controller.startScan');
    // 🔴 The permission step has to be inside a catch of its own. Uncaught, a
    // throw here (permission_handler reports "a request is already running" and
    // "no Activity" as PlatformExceptions) left this method by the side door:
    // `main.dart`'s platformDispatcher.onError swallows it into the diagnostic
    // log only, so logcat showed nothing, the screen showed the empty list, and
    // 重新掃描 looked dead (2026-11-14, ROG Phone 9 Pro, 0.7.51+26111340).
    final bool ok;
    try {
      ok = await _ble.ensurePermissions();
    } catch (e) {
      debugPrint('OSB scan: permission check threw: $e');
      _setError(e.toString());
      _event('scan aborted: permission check failed: $e');
      notifyListeners();
      return;
    }
    if (!ok) {
      debugPrint('OSB scan: aborted — permission denied');
      // No `deviceId`: a scan is not about a unit, and the code is radio-level
      // anyway (see [_setError]).
      _setError('permission_denied');
      _event('scan aborted: permission denied');
      notifyListeners();
      return;
    }
    _wantScan = true;
    _event('scan start');
    debugPrint('OSB scan: permissions ok, starting');
    try {
      await _ble.startScan(timeout: timeout);
      debugPrint('OSB scan: started');
      // design 0088 §3 #2 — a successful scan proves the ADAPTER works and
      // nothing else. Clearing a unit's connect failure here would wash away
      // the FB-52 / FB-58 latches on an unrelated scan.
      _clearRadioError();
    } on FlutterBluePlusException catch (e) {
      final code = _adapter == BluetoothAdapterState.unauthorized
          ? 'bluetooth_unauthorized'
          : 'bluetooth_off';
      _setError(code);
      debugPrint('OSB scan: failed ($code): ${e.description ?? e.code}');
      _event('scan failed ($code): ${e.description ?? e.code}');
      notifyListeners();
    } catch (e) {
      _setError(e.toString());
      debugPrint('OSB scan: failed: $e');
      _event('scan failed: $e');
      notifyListeners();
    }
  }

  /// Stop the current scan.
  Future<void> stopScan() {
    _wantScan = false;
    return _ble.stopScan();
  }

  /// W-3: a per-device page is on screen — from ANY entrance (ruled 2026-08-12).
  ///
  /// 🔴 This used to be `DevicesPage._openDetail`'s private business: it stopped
  /// the scan before pushing and started it again on the way back. That is a
  /// rule about a WINDOW ("somebody is looking at one unit") wearing the shape
  /// of a rule about a CALL SITE, and it only held while that call site was the
  /// only way in. The app-bar pill is a second entrance and the home tiles are a
  /// third — both push from the shell, which has no idea a list is scanning
  /// behind it — so the radio would have run for as long as the user read the
  /// page. That is the disagreement `_openDetail` warned about in so many words:
  /// the GNSS and G-force gates already call this window "somebody is looking",
  /// and one of them leaving a radio on only ever shows up as battery.
  ///
  /// So the page reports itself, exactly as it already does to those two gates,
  /// and the scan reads the same signal. Whoever pushes it is no longer a fact
  /// anyone has to know.
  void setDetailVisible(bool visible) {
    if (_detailVisible == visible) return;
    _detailVisible = visible;
    if (visible) {
      // 🔴 `_ble.stopScan()`, NOT `stopScan()`. The latter clears `_wantScan`,
      // and `_wantScan` is the record of the devices tab WANTING a scan — the
      // one thing that has to survive being covered up, or the list comes back
      // blind and the adapter-turned-on re-fire below never happens either.
      unawaited(_ble.stopScan());
    } else if (_wantScan) {
      unawaited(startScan());
    }
  }

  // ---- connection -------------------------------------------------------

  /// Connect to a device by BLE id. Cancels any pending auto-reconnect, ensures
  /// permissions, and remembers the id as the auto-reconnect target.
  /// True when the radio state is KNOWN to make a connect impossible.
  ///
  /// FB-44. Deliberately NOT `s != on`: on iOS the CBCentralManager starts at
  /// `.unknown` and transitions to `.poweredOn` a few hundred ms later (D.1), so
  /// treating "not yet on" as "off" would refuse every connect made in that
  /// window — including the auto-reconnect armed at cold start, which is the
  /// path a user never taps and therefore never learns to retry. Only the two
  /// states that positively assert the radio is unusable count.
  static bool adapterBlocksConnect(BluetoothAdapterState s) =>
      s == BluetoothAdapterState.off ||
      s == BluetoothAdapterState.unauthorized;

  /// The `lastError` a blocked or failed connect deserves, given the radio
  /// state. Pure + unit-testable (the Platform gate is a parameter).
  ///
  /// FB-44: `connectToSaved` used to label ANY caught error `device_stale` on
  /// iOS. A 40-hour capture (`2026.07.31/002`) holds ten rounds of
  /// `CBManagerStatePoweredOff` reaching the user as "this device may no longer
  /// exist, pick another" — wrong advice about hardware that was sitting right
  /// there — and, worse, writing `saved connect failed (stale?)` into the
  /// diagnostic log ten times. That line is the signal we count stale NSUUIDs
  /// with, so every Bluetooth-off episode was inflating the very statistic used
  /// to justify the rebind work. A radio that is off explains the failure
  /// completely; nothing about the saved id is implicated.
  ///
  /// FB-53: [error] narrows the iOS fallback. `device_stale` used to absorb
  /// every failure the adapter state did not explain, including the commonest
  /// one of all — a unit that is simply not in range. See [fbpErrorCodeOf] for
  /// why the plugin's exception is read by type and code and never by message.
  ///
  /// FB-53: and every remaining failure gets `connect_failed` rather than null.
  /// Null used to mean "a non-iOS failure with the radio up — say nothing", and
  /// what the caller then said instead was `e.toString()`, which no screen can
  /// render. An Android GATT 133 arrives as a `FlutterBluePlusException` the
  /// plugin merely relayed (`platform: _nativeError`, `bluetooth_device.dart`
  /// :169-172), so it is deliberately NOT decoded here — and with the ladder no
  /// longer wrapping a failed first connect in a minute of "Reconnecting…", a
  /// quick-pick tap that ended that way left the dashboard showing the words it
  /// shows before anybody has tapped anything. Vague and correct beats silent;
  /// the specific instructions stay with the codes that earned them.
  ///
  /// The one null left is the deliberate one: a connect WE cancelled.
  static String? connectFailureError({
    required BluetoothAdapterState adapter,
    required bool isIOS,
    Object? error,
  }) {
    if (adapter == BluetoothAdapterState.unauthorized) {
      return 'bluetooth_unauthorized';
    }
    if (adapter == BluetoothAdapterState.off) return 'bluetooth_off';
    switch (fbpErrorCodeOf(error)) {
      // The radio went down between the preflight above and the connect. Same
      // fact, later arrival — and the adapter-state stream will catch up.
      case FbpErrorCode.adapterIsOff:
        return 'bluetooth_off';
      // The connect ran out its budget with nothing on the other end. That is
      // an out-of-range or powered-off unit, not a saved id that no longer
      // resolves: on a stale iOS NSUUID CoreBluetooth never answers either, so
      // the two used to be indistinguishable here and the more alarming label
      // won. The remedy differs — one says "walk over to it", the other says
      // "scan again" — which is the whole reason to split them.
      case FbpErrorCode.timeout:
        return 'device_unreachable';
      // WE cancelled it: the FB-53 watchdog is the first thing in this app that
      // does. Blaming the device for our own decision would be a lie. This
      // used to say the branch was unreachable in practice — `connect()`
      // cancels both the retry timer and the watchdog before touching BLE, so
      // by the time a connect can fail there is no canceller left. Since the
      // 2026-12-24 review it is reached: `BleService.connect` throws exactly
      // this code (`BleService.supersededConnectError`) when a newer connect or
      // a disconnect took its link over mid-attempt, and that attempt was
      // withdrawn, not failed.
      case FbpErrorCode.connectionCanceled:
        return null;
      case _:
        break;
    }
    return isIOS ? 'device_stale' : 'connect_failed';
  }

  /// The plugin's OWN error code behind [error], or null when the failure did
  /// not originate in flutter_blue_plus's own logic.
  ///
  /// FB-53 R6. `FlutterBluePlusException.code` is two different numbers wearing
  /// one field: on the paths the plugin raises itself it is an index into
  /// [FbpErrorCode] (`utils.dart:19`, `bluetooth_device.dart:157`), and on the
  /// paths that merely relay the platform it is the native disconnect reason
  /// carrying the same small integers with entirely different meanings
  /// (`bluetooth_device.dart:169-172`, thrown with `platform: _nativeError`).
  /// Reading the code without checking `platform` first would read an Android
  /// GATT status 1 as `timeout`. The range check covers a future plugin
  /// version growing the enum past what this build knows.
  ///
  /// Typed on purpose, and FB-44 is why: the classifier it replaces matched on
  /// message text, and ten `CBManagerStatePoweredOff` episodes in one 40-hour
  /// capture were shown to the user as hardware that no longer existed. A
  /// human-readable description is not an API.
  static FbpErrorCode? fbpErrorCodeOf(Object? error) {
    if (error is! FlutterBluePlusException) return null;
    if (error.platform != ErrorPlatform.fbp) return null;
    final code = error.code;
    if (code == null || code < 0 || code >= FbpErrorCode.values.length) {
      return null;
    }
    return FbpErrorCode.values[code];
  }

  /// Connect to [deviceId].
  ///
  /// [requestedId] is the SAVED record's id when [deviceId] is not it — i.e. an
  /// iOS rebind ([connectToSaved]). Two things hang off it, both design 0068:
  /// the identity yardstick ([_expectedMac]) is read from the record the USER
  /// asked for rather than from the id we happened to dial, and a failure is
  /// filed under that id as well ([ConnectionError.requestedId], FB-87).
  /// [autoTrigger] marks a connect the APP decided to make, not the user.
  ///
  /// FB-113. Two things hang off it and both are about not lying:
  ///
  /// 1. `connect → X` is read corpus-wide as "the user pressed connect" —
  ///    `docs/todo-p1.md:84` reads whole batches that way, and the 2026.09.04/003
  ///    analysis identified the end of a 22-minute gap by exactly that line. An
  ///    automatic connect that wrote the same line would delete that signal from
  ///    every future log. So the trigger is appended to the note rather than the
  ///    line being reused as-is: the `connect → <hash>` prefix every existing
  ///    reader parses is untouched, and what follows says who decided.
  /// 2. [_manualDisconnect] is NOT cleared. A user who unplugged by hand has
  ///    said what they want; the stall gate refuses to fire while that flag is
  ///    set (see [_fireStallRetry]), and clearing it here would let a later
  ///    automatic path undo the user's own decision.
  Future<void> connect(String deviceId,
      {Duration? timeout,
      ProductClass? seedClass,
      String? requestedId,
      String? autoTrigger}) async {
    // design 0103: a unit already held as a SECONDARY link must be released
    // before the primary connects to it — two Dart links on one physical
    // connection is the 2026-08-13 doubled-GATT fault. Also where a power
    // bank's exclusivity starts (other links pause before it connects). Null
    // in a normal build, so nothing here awaits.
    final ml = _multiLink;
    if (ml != null) await ml.beforePrimaryConnect(deviceId);
    _reconnectTimer?.cancel();
    // FB-53: a manual connect supersedes an armed autoConnect and its deadline
    // — the user has just restated, by hand, what they want to be connected to.
    _cancelAutoConnectWatchdog();
    _autoConnectGaveUp = false;
    _reconnectAttempts = 0; // fresh manual connect resets the backoff
    // FB-52: but the SETUP-failure run only resets when the target changes.
    // Tapping connect again on the same unit is the user retrying the thing
    // that just failed three times; treating it as a clean slate is exactly how
    // `2026.08.03/003` kept the give-up path out of reach for fourteen minutes.
    //
    // Compared against [_setupFailuresDeviceId] and NOT against
    // `_desiredDeviceId`: the latter is nulled by [disconnect], so on every
    // path that leaves and re-enters through it — [reconnectCurrent], i.e. the
    // give-up card's own button — the comparison was against null and always
    // said "different unit".
    if (_setupFailuresDeviceId != deviceId) {
      _setupFailuresSinceReady = 0;
      _reachFailuresSinceReady = 0; // design 0087 — switching device clears both
      _stallRetrySpent = false; // FB-113 — no run left to have spent
      _setupFailuresDeviceId = deviceId;
    }
    // FB-87 ①: in the same breath, always — including when the id did not
    // change, because the same unit can be reached with and without a rebind
    // and a leftover requested id would attribute this run to a page the user
    // is no longer on.
    _setupFailuresRequestedId = requestedId == deviceId ? null : requestedId;
    // FB-113: an automatic connect must not overwrite the user's own decision
    // to stay disconnected. The gate already refuses to fire when this is set,
    // so this guard is the second of the two — cheap, and it means a future
    // caller that forgets the gate cannot silently undo a manual disconnect.
    if (autoTrigger == null) _manualDisconnect = false;
    _desiredDeviceId = deviceId;
    // design 0068 (C): who we were ASKED for, and what that record says this
    // unit's address is. Read from the requested record and not from
    // `deviceId`, because on a rebind the record still lives under the old id —
    // the same reason `seedClass` exists two lines below.
    _requestedDeviceId = requestedId == deviceId ? null : requestedId;
    _rebindAttempted = false; // design 0077 R6 — per connection
    _expectedMac = _devices?.deviceFor(requestedId ?? deviceId)?.mac;
    _identity = IdentityVerdict.unchecked;
    // design 0078 G1: a fresh target means the previous run of refused frames
    // (if any) is over, so the next one gets its own diagnostic line.
    _foreignFrameFrom = null;
    // FB-43: seed routing NOW, not at `ready`. The pack/power-bank layout is
    // chosen while the link is still coming up, and on a stale iOS NSUUID that
    // can take ~10 s. `seedClass` covers a rebound id whose record still lives
    // under the OLD id (connectToSaved); the lookup covers everything else.
    final looked = _devices?.deviceFor(deviceId)?.productClass;
    _seedClass = seedClass ?? looked ?? ProductClass.unknown;
    _seedSource = seedClass != null
        ? 'explicit'
        : (looked != null && looked != ProductClass.unknown ? 'saved' : 'none');
    // design 0088 §3 #3 — the user is retrying THIS unit, so THIS unit's
    // failure stops being current. Another unit's does not: that is FB-87 ④,
    // and before the map this line took it with it.
    _clearErrorFor(deviceId);
    notifyListeners();

    // The id is hashed in the TEXT but kept raw in the `deviceId` column: the
    // column is the scoping key and is hashed on its way out (`_sectionLabel`),
    // whereas the note is rendered verbatim. On Android the raw id is a MAC.
    _event(
        'connect → ${shortDeviceHash(deviceId)}'
        '${autoTrigger == null ? '' : ' (auto: $autoTrigger)'}',
        deviceId: deviceId);
    // design 0097: a demo unit needs no radio, so neither the Bluetooth
    // permission nor the adapter state may stand in its way — a reviewer who
    // declined the permission must still be able to see the app work.
    final isDemo = isDemoDeviceId(deviceId);
    final ok = isDemo || await _ble.ensurePermissions();
    if (!ok) {
      _setError('permission_denied',
          deviceId: deviceId, requestedId: _requestedDeviceId);
      _event('connect aborted: permission denied', deviceId: deviceId);
      notifyListeners();
      return;
    }
    // FB-44: refuse before touching BLE when the radio is known to be off or
    // unauthorized. Handled here rather than by decoding the platform error it
    // would otherwise throw, because the adapter state is a typed enum this
    // controller already tracks and already uses for exactly this distinction
    // in [startScan], whereas the error is a per-platform message string
    // ('CBManagerStatePoweredOff') with no documented Android counterpart we
    // have a capture for. Returning rather than throwing matches the
    // permission branch directly above; the device sheet already shows a
    // "Bluetooth is off" note driven by [isAdapterOn].
    if (!isDemo && adapterBlocksConnect(_adapter)) {
      // Non-null by construction — the guard above means the adapter is off or
      // unauthorized and the classifier answers both — but not asserted with
      // `!`: a crash would be a worse way to learn otherwise than a blank line.
      final code = connectFailureError(adapter: _adapter, isIOS: Platform.isIOS);
      if (code != null) {
        _setError(code, deviceId: deviceId, requestedId: _requestedDeviceId);
      }
      _event('connect aborted: $code', deviceId: deviceId);
      notifyListeners();
      return;
    }
    try {
      await _ble.connect(deviceId, timeout: timeout);
    } catch (e) {
      // FB-53: classify on the way out. This used to store `e.toString()`, and
      // a raw exception string is a value no screen has a branch for — so the
      // give-up card, whose "try again" button lands right back here through
      // [reconnectCurrent], erased itself the moment the retry also failed.
      // The classifier returns null for exactly one case, a connect we
      // cancelled ourselves, and there the canceller's own reason stands.
      final reason = connectFailureError(
          adapter: _adapter, isIOS: Platform.isIOS, error: e);
      // FB-87 ①: under BOTH names when a rebind gave the attempt two.
      if (reason != null) {
        _setError(reason, deviceId: deviceId, requestedId: _requestedDeviceId);
        // design 0087 §3.4 — count it only when the reason is "we could not
        // reach the unit". A radio that is off or a permission that was
        // refused is NOT that, and letting either of them latch would put
        // "check the unit is nearby and powered" on screen — three
        // instructions that cannot work with the radio down. The give-up
        // hints were split for the same reason (connection_failure.dart:71).
        if (kReachFailureCodes.contains(reason)) _reachFailuresSinceReady++;
      }
      _event('connect error: $e', deviceId: deviceId);
      notifyListeners();
      rethrow;
    }
  }

  /// Drop and re-establish the current link, keeping the same target and the
  /// same routing seed.
  ///
  /// Offered by [ClassPendingView] because it is the only action that actually
  /// addresses the cause: `0x10` answers the 1 Hz `#` poll, so a class that
  /// never resolves means the poll is not getting out, and a fresh link is what
  /// clears that. Re-sending the poll would not — the poll is the thing
  /// failing, so a resend is a no-op in exactly the case that needs it. That
  /// is why no automatic re-poll was built.
  Future<void> reconnectCurrent() async {
    final target = _desiredDeviceId ?? _ble.connectedDeviceId;
    if (target == null) return;
    final seed = _seedClass == ProductClass.unknown ? null : _seedClass;
    // Straight through disconnect(), which clears _desiredDeviceId and the
    // seed; re-supply both rather than reaching around it.
    await disconnect();
    await connect(target, seedClass: seed);
  }

  /// The exact message the darwin plugin returns when iOS does not recognise a
  /// peripheral id — `FlutterBluePlusPlugin.m`, the `retrievePeripheralsWith
  /// Identifiers` lookup that precedes every connect.
  ///
  /// 🔴 A STRING, AND THAT IS A KNOWN DEBT. FB-44's rule is that a
  /// human-readable description is not an API, and it was learned the hard way:
  /// a message match told ten `CBManagerStatePoweredOff` episodes that their
  /// hardware no longer existed. It is broken here because there is no
  /// alternative — the plugin raises this one as a plain `PlatformException`
  /// with no `FbpErrorCode` behind it, and `FbpErrorCode` has no member that
  /// means "unknown peripheral" (checked against flutter_blue_plus 1.36.8).
  ///
  /// What makes it tolerable is the direction it fails in. If a plugin upgrade
  /// reworded this, [isUnknownPeripheralError] stops saying yes, and a rebind
  /// that never happens costs the user one manual re-add. The opposite mistake
  /// — mistaking some other failure for "id unknown" — is the one that connects
  /// to the wrong machine, and it would take the plugin actively renaming a
  /// different error to this. `identity_verification_test.dart` pins the string
  /// verbatim so the upgrade shows up as a red test rather than as silence.
  static const unknownPeripheralMessage = 'Peripheral not found';

  /// Does [error] mean "iOS has never heard of this id"?
  ///
  /// This is the ONLY evidence that a saved id has actually gone stale. Design
  /// 0068 §1: three independent observations say the identifier is stable for a
  /// given phone and unit (the vendor's own app shows the same UUIDs we do; the
  /// units advertise public static addresses; one saved id survived eleven days
  /// across sessions in `2026.08.14/004`), so "stale" is rare and everything
  /// else that used to trigger a rebind was something else wearing its clothes.
  static bool isUnknownPeripheralError(Object? error) =>
      error is PlatformException &&
      error.code == 'connect' &&
      (error.message ?? '').contains(unknownPeripheralMessage);

  /// The id to retry [device] on after its own id was refused, or null for
  /// "do not rebind".
  ///
  /// Everything about WHEN to rebind lives here; [rebindSavedDeviceId] decides
  /// only which candidate, given that we are rebinding at all.
  ///
  /// 🔴 Pure, and [isIOS] is a parameter for the reason FB-75's
  /// `autoConnectTargetVisible` is: the host that runs the tests reports
  /// `Platform.isIOS == false`, so a branch that reads the real thing is the one
  /// branch the suite cannot reach — and it is the only branch with a failure
  /// mode.
  static String? rebindTargetFor({
    required SavedDevice device,
    required Object error,
    required Map<String, String> candidates,
    required Iterable<String> savedNames,
    required bool isIOS,
  }) {
    if (!isIOS) return null;
    if (!isUnknownPeripheralError(error)) return null;
    final target = rebindSavedDeviceId(
      savedId: device.id,
      savedName: device.name,
      candidates: candidates,
      savedNames: savedNames,
      useNameKey: true,
    );
    return target == device.id ? null : target;
  }

  String? _rebindTargetFor(SavedDevice device, Object error) => rebindTargetFor(
        device: device,
        error: error,
        candidates: {for (final r in _scanResults) r.id: r.name},
        // The OTHER saved records — two of the user's own units sharing a name
        // is the case this refuses to guess at (design 0068 §4).
        savedNames: [
          for (final d in savedDevices)
            if (d.id != device.id) d.name,
        ],
        isIOS: Platform.isIOS,
      );

  /// Connect to a previously-saved device.
  ///
  /// D.3 / design 0068 (B): the saved id is dialled FIRST, always. Only if iOS
  /// answers that it does not know that id — the one failure that actually
  /// proves it is stale — do we look for a unit advertising the same name and
  /// try that instead. Android keeps using the stable MAC unchanged, as it
  /// always has.
  ///
  /// 🔴 What this replaced: the rebind used to happen BEFORE the connect,
  /// triggered by the saved id being absent from the current scan. That test
  /// catches "the unit is out of range" and "we are connected to it" far more
  /// often than it catches a stale id — `2026.08.14/004` §5 S1 is the app
  /// rebinding a perfectly valid id, two seconds after four connects to it, and
  /// landing on a different physical capacitor.
  Future<void> connectToSaved(SavedDevice device) async {
    try {
      await connect(device.id, seedClass: device.productClass);
      return;
    } catch (e) {
      final target = _rebindTargetFor(device, e);
      if (target == null) {
        _reportSavedConnectFailure(device.id, e, requestedId: null);
        rethrow;
      }
      _event('rebound saved id ${shortDeviceHash(device.id)} → '
          '${shortDeviceHash(target)} (name=${device.name}) — iOS does not '
          'know the saved id');
      try {
        await connect(target,
            seedClass: device.productClass, requestedId: device.id);
      } catch (e2) {
        _reportSavedConnectFailure(target, e2, requestedId: device.id);
        rethrow;
      }
    }
  }

  /// Classify and record a failed connect to a SAVED unit.
  ///
  /// [deviceId] is the id we dialled; [requestedId] the saved record's id when
  /// they differ (FB-87 ①).
  void _reportSavedConnectFailure(String deviceId, Object e,
      {required String? requestedId}) {
    // iOS: a failed connect to a saved record usually means the NSUUID is
    // stale — flag it so the UI can prompt a re-pick instead of spinning.
    //
    // FB-44: "usually" is doing real work in that sentence, and the code used
    // to ignore it. The same classifier the preflight uses decides here too,
    // so a failure that arrives with the radio down is never labelled stale —
    // including the residual case the preflight cannot catch, where the
    // adapter state has not caught up with the radio yet. The `(stale?)`
    // marker travels with the label rather than with the platform, because
    // that marker is what the stale-NSUUID counts are grepped from.
    //
    // FB-53: and the exception itself now gets a vote. Passing it is what
    // keeps `(stale?)` off the line — and out of the counts — for a unit that
    // was merely out of range, which the timeout says in so many words.
    //
    // A count discontinuity comes with that: on iOS a stale NSUUID ALSO
    // surfaces as this same timeout (CoreBluetooth never answers either
    // way), so out-of-range and stale are indistinguishable here and both
    // now land in `device_unreachable`. `(stale?)` therefore all but
    // vanishes from field logs at this version — a falling count means the
    // label moved, not that stale ids stopped happening.
    final reason = connectFailureError(
        adapter: _adapter, isIOS: Platform.isIOS, error: e);
    final stale = reason == 'device_stale';
    // FB-86: against the id [connect] was given and [connectedDeviceId] now
    // reports. FB-87 ①: and against the saved record's id as well when a rebind
    // made them differ — that second id is the one every screen is keyed by, so
    // filing only under the first hides the failure from the page showing it.
    if (reason != null) {
      _setError(reason, deviceId: deviceId, requestedId: requestedId);
    }
    _event('saved connect failed${stale ? ' (stale?)' : ''}: $e');
    notifyListeners();
  }

  /// User-initiated disconnect (suppresses auto-reconnect).
  Future<void> disconnect() async {
    _manualDisconnect = true;
    _manualDisconnects++;
    _desiredDeviceId = null;
    _seedClass = ProductClass.unknown; // no target ⇒ nothing to route for
    _reconnectTimer?.cancel();
    // FB-53: an armed autoConnect outlives its target unless someone says so.
    _cancelAutoConnectWatchdog();
    _autoConnectGaveUp = false;
    await _ble.disconnect();
  }

  // ---- commands (UI gates which modes are sent) ------------------------

  /// Raw write (a Write WITH response — see [BleService.writeCommand]).
  Future<void> writeCommand(List<int> bytes) => _ble.writeCommand(bytes);

  /// The unit on the primary link now, as a [ModeWriteTarget] for the command
  /// methods below. A flow takes it once — after any hand-over to the primary,
  /// before its confirmation — and passes it to every write and watch step.
  ModeWriteTarget captureModeWriteTarget() {
    final id = _ble.connectedDeviceId;
    return ModeWriteTarget._(id, _session.sessionIdFor(id));
  }

  /// Whether the primary link is still [target]'s unit, on the same
  /// connection. `_ble.connectedDeviceId`, not [connectedDeviceId]: the
  /// latter falls back to the id last ASKED for, and a write goes to the link
  /// actually held.
  bool isModeWriteTarget(ModeWriteTarget target) =>
      modeWriteTargetState(target) == ModeWriteTargetState.held;

  /// [target]'s [ModeWriteTargetState] now. A drop ends the session at
  /// `disconnected`, so "nothing else on the link and no session for the
  /// unit" is the drop; a session for it that is not the target's is a
  /// reconnect, i.e. [ModeWriteTargetState.other].
  ModeWriteTargetState modeWriteTargetState(ModeWriteTarget target) {
    final id = _ble.connectedDeviceId;
    final session = _session.sessionIdFor(target.deviceId);
    if (id == target.deviceId && session == target.sessionId) {
      return ModeWriteTargetState.held;
    }
    if ((id == null || id == target.deviceId) && session == null) {
      return ModeWriteTargetState.linkDown;
    }
    return ModeWriteTargetState.other;
  }

  /// The WATCH side of [checkModeWriteTarget]: true while [target] is held
  /// (or none is given), false when its link is down — the caller then reads
  /// "no reading", exactly as before targets existed — and throws
  /// [WriteTargetChanged], after one line, only when another unit or
  /// connection is on the link.
  bool watchModeWriteTarget(ModeWriteTarget? target, {required String step}) {
    if (target == null) return true;
    switch (modeWriteTargetState(target)) {
      case ModeWriteTargetState.held:
        return true;
      case ModeWriteTargetState.linkDown:
        return false;
      case ModeWriteTargetState.other:
        _event('write refused: target changed step=$step',
            deviceId: target.deviceId);
        throw const WriteTargetChanged();
    }
  }

  /// Units with a mode-write flow in flight (2026-12-24 review), keyed by
  /// [ModeWriteTarget.deviceId] — a null key is the link that reports no id.
  ///
  /// Here and not in a widget's State: a flow outlives its control area (a
  /// rotation moves the controls to another subtree, leaving the page and
  /// coming back builds new ones, a capacitor's body changes when its class
  /// resolves), and a lock that a rebuild forgets is how one unit got two
  /// interleaved plans — 斷電 and 上鎖 both in flight, ending on whichever
  /// write happened to land last.
  final Set<String?> _modeWritesInFlight = <String?>{};

  /// Whether a mode-write flow (復電／斷電／上鎖, the capacitor's self-check
  /// or restore) is in flight for [deviceId]. Controls that send one of
  /// those writes disable themselves while this is true.
  bool modeWriteInFlight(String? deviceId) =>
      _modeWritesInFlight.contains(deviceId);

  /// Mark a flow for [deviceId] as started. Returns false, and changes
  /// nothing, when one already is: the caller must then not send anything.
  /// Every true is paired with [endModeWrite] in a `finally`.
  bool beginModeWrite(String? deviceId) {
    if (!_modeWritesInFlight.add(deviceId)) return false;
    notifyListeners();
    return true;
  }

  /// The flow for [deviceId] has ended, however it ended.
  void endModeWrite(String? deviceId) {
    // Cleared by [dispose], so a flow finishing after teardown notifies no one.
    if (_modeWritesInFlight.remove(deviceId)) notifyListeners();
  }

  /// Throws [WriteTargetChanged], after one diagnostic line, when [target] is
  /// given and no longer [isModeWriteTarget]; does nothing otherwise. [step]
  /// names what was refused (`auth`, `mode`, `watch` …) for that line.
  ///
  /// Strict: a dropped link is refused too (nothing can be written to it, and
  /// the snack's "the connection changed" is true of a drop). Watches use
  /// [watchModeWriteTarget]. The command methods call this themselves.
  void checkModeWriteTarget(ModeWriteTarget? target, {required String step}) {
    if (target == null || isModeWriteTarget(target)) return;
    // Filed under the unit the flow was FOR: that is whose story this is.
    _event('write refused: target changed step=$step',
        deviceId: target.deviceId);
    throw const WriteTargetChanged();
  }

  /// Release: mode 0x00 (normal) + auth in one 15-byte write.
  ///
  /// 🔴 **Was 0x06 until 2026-07-30.** Labelled captures of two
  /// batteries actually sitting in cut-off show eight 0x06 writes — three
  /// cb/pwSum combinations across both derivation rules, plus bare mode frames
  /// with no auth at all — and `0x23` never moved once. Every real transition in
  /// those captures happened minutes away from any write of ours.
  ///
  /// That eliminates the auth value and the auth requirement as causes and
  /// leaves the mode code. The distributor states the write encoding as
  /// 0x00 normal / 0x01 anti-theft / 0x02 cut-off, so returning to normal means
  /// writing normal.
  ///
  /// ✅ **0x00 is proven to work (2026-08-14).** This comment used to say the
  /// opposite — "not yet proven, no capture holds a successful write, the
  /// evidence is elimination plus the vendor's own numbering". Three
  /// independent packs have now been released with it, 5 successes in 5
  /// attempts, `0x23` moving 2–89 ms after the write, all within one session.
  /// One release was from anti-theft (0x01) rather than cut-off (0x02).
  ///
  /// ⚠️ **Nothing below changes.** Callers must still not report success on a
  /// write returning — if anything the case is stronger now that we can measure
  /// it: one of six writes drew no response at all and only landed because the
  /// retry loop resent it 3.12 s later (61 ms on the second attempt). A caller
  /// that trusted the returning write would have reported success on a pack
  /// that was still cut off. They poll the
  /// device's own reported mode (0x23, which streams at roughly 1 Hz) for a few
  /// seconds afterwards and say what actually happened: changed → report the
  /// state the device now claims; unchanged → say the command went out and the
  /// device did not move. That turns every attempt into evidence, which is the
  /// only way this value gets confirmed at all.
  ///
  /// [target] (2026-12-24 review): refuse rather than write to another unit —
  /// see [checkModeWriteTarget]. Omitted, nothing changes. The same holds for
  /// every command method below that takes one.
  Future<void> releaseCutOff(
      {required int cb, required int pwSum, ModeWriteTarget? target}) async {
    checkModeWriteTarget(target, step: 'mode');
    await _ble.switchMode(ModeArg.unlock,
        cb: cb, pwSum: pwSum, expectDeviceId: target?.deviceId);
  }

  /// Generic mode switch — caller MUST gate which [mode] codes it sends.
  Future<void> switchMode(int mode,
      {required int cb, required int pwSum, ModeWriteTarget? target}) async {
    checkModeWriteTarget(target, step: 'mode');
    await _ble.switchMode(mode,
        cb: cb, pwSum: pwSum, expectDeviceId: target?.deviceId);
  }

  /// Start a super-capacitor's self-check: `0x23` <- `0x06` bundled with auth,
  /// in one 15-byte write (design 0082 Q1 / Q4).
  ///
  /// Named rather than left to [switchMode] for the same reason [releaseCutOff]
  /// is: this is the app's second outbound command that changes device state,
  /// and a named method is what a reviewer can grep for. The caller
  /// (`capacitorSelfCheck` in `ui/dashboard/status_controls_shared.dart`) owns
  /// the class gate and the user confirmation.
  ///
  /// ~~🔴 **There is deliberately NO counterpart that writes the unit back to
  /// [CapacitorStatus.healthy]** (owner's ruling, 2026-08-28).~~ 🔵 Narrowed
  /// 2026-11-10: [capacitorRestoreOutput] exists, for a FAILED check only —
  /// the paragraph below still holds for a check that is running (`0x06`). The app does not
  /// take a device out of self-check — not on a timer, not on give-up, not at
  /// all. Whether writing `0x05` interrupts a check that is still running is
  /// not something we know, and the conservative answer while it is unknown is
  /// to leave the device alone. The accepted cost is stated where the caller
  /// gives up: the unit may still be in self-check, and we say so.
  ///
  /// 🔵 2026-11-10: the caller now sends a standalone [sendAuth] ++ [pollAuth]
  /// first (analysis 2026.11.10-002 §8). The bundled auth keeps direction byte
  /// `0x01` — that is what the engineering app put on the wire in every
  /// accepted self-check; the `0x00` variant came from the consumer app only.
  Future<void> capacitorSelfCheck(
      {required int cb, required int pwSum, ModeWriteTarget? target}) async {
    checkModeWriteTarget(target, step: 'mode');
    await _ble.switchMode(ModeArg.capacitorSelfCheck,
        cb: cb, pwSum: pwSum, expectDeviceId: target?.deviceId);
  }

  /// Write a super-capacitor back to normal (`0x23` <- `0x05` bundled with
  /// auth). ONLY for a unit reporting a failed self-check — see
  /// [ModeArg.capacitorNormal] for the rule and `capacitorRestoreOutput` in
  /// `ui/dashboard/status_controls_shared.dart` for the gate.
  Future<void> capacitorRestoreOutput(
      {required int cb, required int pwSum, ModeWriteTarget? target}) async {
    checkModeWriteTarget(target, step: 'mode');
    await _ble.switchMode(ModeArg.capacitorNormal,
        cb: cb, pwSum: pwSum, expectDeviceId: target?.deviceId);
  }

  /// The last self-check outcome this phone saw, per unit — what the app
  /// remembers about a unit's checks.
  ///
  /// Owner's ruling 2026-12-06 (analysis 2026.12.06-001): a unit was driven to
  /// a fifth failed check in one sitting and then stopped accepting the
  /// restore write. The app does not read the unit's own counter, so this is
  /// only what THIS phone has seen. It puts one extra confirmation in front of
  /// the next check on a unit whose last check failed, and nothing else.
  ///
  /// ~~in memory, never persisted~~ 🔵 Owner ruling 2026-12-24 (review Q2):
  /// persisted (`capacitor_self_check`, schema v34), because a guard that
  /// forgets on restart lets the same unit be failed repeatedly across a few
  /// launches without the question ever being asked twice. This map is still
  /// the one the guard reads; the table is its copy on disk, loaded once by
  /// [restoreSelfChecks] and written on every [noteSelfCheckResult].
  final Map<String, SelfCheckRecord> _selfChecks = <String, SelfCheckRecord>{};

  /// Whether [_selfChecks] holds everything the database knew — false from
  /// construction (with a repo) until [restoreSelfChecks] delivers, and for
  /// good if that read failed.
  late bool _selfChecksKnown;

  /// Hand over the records read from the database before this controller
  /// existed (`AppServices.create`, the same shape as [restoreArm]).
  ///
  /// Null means the read failed: the guard then stays conservative for every
  /// unit this run has not itself seen a result for (see
  /// [selfCheckFailedBefore]). An entry this run already wrote is newer than
  /// anything on disk and is kept.
  void restoreSelfChecks(List<SelfCheckRecord>? records) {
    if (records == null) return;
    for (final r in records) {
      _selfChecks.putIfAbsent(r.deviceId, () => r);
    }
    _selfChecksKnown = true;
    notifyListeners();
  }

  /// The last self-check outcome this phone recorded for [deviceId], or null
  /// when it has none (or [deviceId] is null) — the device page's
  /// 「上次檢測」 line.
  SelfCheckRecord? selfCheckRecordFor(String? deviceId) =>
      deviceId == null ? null : _selfChecks[deviceId];

  /// Whether [deviceId]'s last self-check seen by this phone failed.
  ///
  /// 🔴 Conservative while the database has not answered: with no record from
  /// this run and the stored ones not (yet) known, it answers TRUE. The cost
  /// of a wrong true is one extra confirmation dialog; the cost of a wrong
  /// false is the guard silently off for a unit that may be one failed check
  /// from refusing the restore write — the 2026-12-06 incident. In
  /// production the read completes before the controller is built
  /// (`AppServices.create`), so this matters only if that read FAILED.
  bool selfCheckFailedBefore(String? deviceId) {
    if (deviceId == null) return false;
    final r = _selfChecks[deviceId];
    if (r != null) return r.failed;
    return !_selfChecksKnown;
  }

  /// Record how a self-check on [deviceId] ended. A pass clears the mark (and
  /// the streak); a fail extends the streak.
  ///
  /// [foundHolding]: the unit was found already reporting a failed check —
  /// the restore button's path, not a check this phone ran. It still turns
  /// the guard on, as it always did; but when the last record is already a
  /// fail, it is the SAME failure seen again (most often the one this phone
  /// just recorded, whose automatic restore did not take), so it neither
  /// extends the streak nor moves the date.
  void noteSelfCheckResult(String? deviceId,
      {required bool failed, bool foundHolding = false}) {
    if (deviceId == null) return;
    final previous = _selfChecks[deviceId];
    if (foundHolding && (previous?.failed ?? false)) return;
    final record = SelfCheckRecord.next(previous,
        deviceId: deviceId, at: clock.now(), failed: failed);
    _selfChecks[deviceId] = record;
    // design 0097: a demo unit's outcome never reaches the database (the repo
    // refuses it too). Fire-and-forget through [_pending], `_armRepo`'s path,
    // so teardown drains it.
    final repo = _selfCheckRepo;
    if (repo != null && !isDemoDeviceId(deviceId)) {
      _pending.add(repo.write(record).catchError((Object e) {
        _event('self-check record not saved: $e', deviceId: deviceId);
      }));
    }
    notifyListeners();
  }

  /// A rebind (design 0077) re-keys the saved record; the self-check memory
  /// follows it in memory here and on disk in `DeviceRepo.rebind`.
  void _rebindSelfCheck(String oldId, String newId) {
    final r = _selfChecks[oldId];
    if (r == null || _selfChecks.containsKey(newId)) return;
    _selfChecks[newId] = SelfCheckRecord(
      deviceId: newId,
      checkedAt: r.checkedAt,
      failed: r.failed,
      failStreak: r.failStreak,
    );
  }

  /// EXPERIMENTAL — send ONLY the mode sub-frame, skipping the auth frame.
  /// Unproven: the device MAY ignore commands without auth. Provided as a
  /// car-side fallback to test whether auth is actually required.
  Future<void> switchModeOnly(int mode) => _ble.modeSet(mode);

  /// EXPERIMENTAL release with no auth (mode 0x00 only). See [switchModeOnly].
  Future<void> releaseCutOffModeOnly() => switchModeOnly(ModeArg.unlock);

  /// Send the `0x23` read-back/poll frame (`b8 23 01 00 9a 26`).
  ///
  /// The engineering app emits this right after every mode write (live HCI
  /// capture); a lone mode+auth write was observed to be intermittent
  /// (FB 2026.08.04/003), so [releaseCutOff] now pairs each write with this poll
  /// to match the known-good sequence (design 0036 §10).
  Future<void> pollMode({ModeWriteTarget? target}) async {
    checkModeWriteTarget(target, step: 'mode-read');
    await _ble.modeReadBack(expectDeviceId: target?.deviceId);
  }

  /// Standalone verify-auth (9-byte auth frame).
  Future<void> sendAuth(
      {required int cb, required int pwSum, ModeWriteTarget? target}) async {
    checkModeWriteTarget(target, step: 'auth');
    await _ble.sendAuth(
        cb: cb, pwSum: pwSum, expectDeviceId: target?.deviceId);
  }

  /// Read back `0x2A` (`b82a01009326`) — the engineering app sends this right
  /// after its standalone auth; the unit answers `b82a01010092` (first payload
  /// byte `00`) on every connection in the HCI captures (2026.11.10-002 §8).
  /// A read: it cannot take the device anywhere.
  Future<void> pollAuth({ModeWriteTarget? target}) async {
    checkModeWriteTarget(target, step: 'auth-read');
    await _ble.authReadBack(expectDeviceId: target?.deviceId);
  }

  // ⛔ `setThresholds` / `setThresholdsRaw` deleted 2026-11-09 (design 0098
  // Q2) — this app never writes `0x2B`. See `BleService`.

  /// Send one keep-alive byte on demand.
  Future<void> pokeKeepAlive() => _ble.pokeKeepAlive();

  // ---- stream handlers --------------------------------------------------

  /// The `class-resolve:` line — the one entry that makes class resolution
  /// measurable in a field log. Emitted once per connection ATTEMPT: on the
  /// first device-type byte, or on disconnect if none ever came.
  ///
  /// ```
  /// class-resolve: ready→0x10 412ms | seed=saved | kaFail=0 | class=0x22
  /// class-resolve: ready→0x10 never | seed=none  | kaFail=3 | class=none
  /// class-resolve: ready=never      | seed=saved | kaFail=0 | class=none
  /// ```
  ///
  /// The third form is what makes the sample honest. An attempt that never
  /// reached `ready` has no interval to state, but it is still an attempt that
  /// failed to resolve a class — and those are common in field logs. Emitting
  /// nothing for them would condition every distribution drawn from this line
  /// on the link having come up at least once, which is precisely the case
  /// where nothing went wrong.
  ///
  /// The last three fields are the point of the line: they are app-internal
  /// state with NO substitute anywhere in a field log, whereas the interval
  /// itself can also be recovered after the fact from the link and frame
  /// timestamps.
  ///
  /// * `ready→0x10` — the interval behind [kClassPendingTimeout], stated
  ///   per connection so a live build can be checked against the corpus
  ///   distribution instead of only recomputed from it.
  /// * `seed=` — how often FB-43's seed fix (`7a0965c`) actually fires. That
  ///   fix has never shipped, so its real-world hit rate is unknown.
  /// * `kaFail=` — tests the §10.2 hypothesis directly: a class that never
  ///   resolves should be accompanied by a broken write path.
  /// * `class=` — separates "no byte" from "a byte we do not recognise", which
  ///   both present as [ProductClass.unknown] and want opposite responses.
  void _logClassResolve({required int? resolvedMs}) {
    if (_classResolveLogged) return;
    // Nothing was attempted, so there is nothing to report. Without this an
    // idle `disconnected` would emit a line describing no connection at all.
    if (!_attemptInFlight) return;
    _classResolveLogged = true;
    final dt = _packResolver.observedDeviceType;
    final cls = dt == null
        ? 'none'
        : '0x${dt.toRadixString(16).padLeft(2, '0').toUpperCase()}';
    // An attempt that never reached `ready` has no interval to state, but it
    // still has to produce a line — see the note on this method's contract.
    final interval = _readyAt == null
        ? 'ready=never'
        : 'ready→0x10 ${resolvedMs == null ? 'never' : '${resolvedMs}ms'}';
    _event('class-resolve: $interval'
        ' | seed=$_seedSource'
        ' | kaFail=${_ble.keepAliveFailures}'
        ' | class=$cls');
  }

  void _onLinkState(BleLinkState s) {
    final wasOnline = _link == BleLinkState.ready;
    _link = s;
    // Any link transition answers the resume probe's question for it.
    _resumeProbeTimer?.cancel();
    _resumeProbeTimer = null;
    // Open the recording session BEFORE logging this transition, so the
    // `link: ready` line itself is already attributed to the unit. The session
    // is closed further down, AFTER the disconnect line is written.
    //
    // Start at `connecting`, not at `ready`. Notifications are
    // subscribed before `setNotifyValue` returns and that call can take up to
    // its 15 s timeout, so waiting for `ready` left every frame in between
    // unattributed — 11.3 % of history rows in one field capture, plus the
    // whole connect-time block (GATT dump, property flags) that a per-device
    // export then silently dropped.
    //
    // NOT earlier than this. `connect()` writes its `connect → X` line and only
    // afterwards tears the previous link down, and packets from the OLD device
    // are still arriving during that window (20 RX lines in one capture).
    // Attributing from `connect →` would file them under X. `connecting` is
    // safe because `connect()` awaits `disconnect()` — which cancels the notify
    // subscription — before entering this state.
    if (s == BleLinkState.connecting) {
      // Each attempt is measured on its own. Resetting here rather than only at
      // `ready` is the whole point: a retry that never comes up would otherwise
      // inherit the previous attempt's "already logged" flag and stay
      // invisible, which is how the failures went missing.
      _classResolveLogged = false;
      _readyAt = null;
      _reachedConnected = false;
      // FB-72: a fresh attempt owns none of the previous one's teardown.
      _selfInitiatedDrop = false;
    }
    // FB-72: only [BleService.disconnect] emits this, so it is the app saying
    // "I am ending this link" — whether the user pressed disconnect or a new
    // `connect()` superseded the attempt in flight. See [_selfInitiatedDrop].
    if (s == BleLinkState.disconnecting) {
      _selfInitiatedDrop = true;
    }
    if (s == BleLinkState.connected) {
      _reachedConnected = true;
      // FB-53: the hand-off has delivered — the OS produced a link. Whatever
      // happens to it next (a GATT setup that stalls, a drop before `ready`)
      // is FB-51/FB-52 territory and the ladder's to answer for. A deadline
      // that survives the reunion would drop a link mid-setup in the 179 s
      // window, or fire a second give-up after the ladder already reported
      // one — pairing `autoConnect gave up` with `auto-reconnect gave up` in
      // the very logs the FB-53 acceptance counts are grepped from.
      _cancelAutoConnectWatchdog();
      // And the give-up itself is spent, not just its deadline. The flag
      // exists to stop the drop that giving up CAUSES from restarting the
      // ladder; a `connected` afterwards is the device saying the premise was
      // wrong — it did come back. Cancelling the timer alone left the flag set
      // for good in the one ordering that matters: the watchdog fires at 180 s,
      // the OS hands the connection over a moment later, and it only reaches
      // `connected` (a stalled GATT setup, FB-51/FB-52). `ready` never arrives,
      // so the clear at `ready` never runs, and from then on every drop of that
      // device is refused a reconnect by the guard below — permanently, until
      // the user connects or disconnects by hand.
      _autoConnectGaveUp = false;
    }
    if (s == BleLinkState.connecting ||
        s == BleLinkState.connected ||
        s == BleLinkState.ready) {
      // Any of the three means an attempt exists and owes a measurement line.
      // Not `connecting` alone: an OS-level autoConnect recovery can surface
      // as `ready` with no preceding transition, and that connection used to
      // produce a line — it must keep producing one.
      _attemptInFlight = true;
      // The handle we actually hold beats the target we last asked for: a
      // capture with two interleaved connects showed the two disagree.
      final id = _ble.connectedDeviceId ?? _desiredDeviceId;
      if (id != null) _session.begin(id);
    }
    // A: log WHY on a drop (flutter_blue_plus disconnect reason), cross-platform.
    if (s == BleLinkState.disconnected && _ble.lastDisconnect != null) {
      _event('link: disconnected (${_ble.lastDisconnect})');
    } else {
      _event('link: ${s.name}');
    }

    // design 0060 §3.3, defences (b) + (c). AFTER the line above so a capture
    // reads in order — `link: connected` and then what it settled. `connected`
    // counts as well as `ready`: the previous process's hand-off was waiting
    // for the OS to produce a link, which it now has, and whatever happens to
    // the GATT setup afterwards is FB-51/FB-52's episode, not that one's.
    if (s == BleLinkState.connected || s == BleLinkState.ready) {
      _absorbColdArm();
    }

    if (s == BleLinkState.ready) {
      // design 0088 §3 #4 — the link came up, so this unit's failure is over
      // AND the radio demonstrably works. The only clear point that legitimately
      // touches both.
      _clearErrorFor(_ble.connectedDeviceId ?? _desiredDeviceId);
      _clearRadioError();
      _reconnectAttempts = 0; // healthy link clears the backoff counter
      // FB-53: the link came up, so whatever was waiting for it can stand down
      // — including an armed autoConnect's deadline, whose whole job was to
      // notice that this never happened.
      _cancelAutoConnectWatchdog();
      _autoConnectGaveUp = false;
      // FB-52: `ready` is the ONLY thing that clears this one. Not a manual
      // connect, not a new attempt — coming up is the only evidence that the
      // run of failures has actually ended.
      _setupFailuresSinceReady = 0;
      _stallRetrySpent = false; // FB-113 — the run is over, so is its attempt
      // design 0087: `ready` is the only evidence the run of unreachable
      // attempts has actually ended, exactly as for the setup run above.
      _reachFailuresSinceReady = 0;
      _packResolver.markConnected(DateTime.now());
      // `ready` is the zero point for the class-resolve measurement, because
      // it is the moment the placeholder can first be shown at all.
      // Anything earlier would fold in the connect/retry churn,
      // which is a different problem (FB-25) with a different fix.
      _readyAt = DateTime.now();
      _classResolveLogged = false;
      // Stamp last-seen on the saved entry (if any). This is only the OPENING
      // stamp; [_onTelemetrySample] keeps it moving while the link lives and
      // the disconnect branch below closes it out — see [_touchLastSeen].
      final id = _ble.connectedDeviceId;
      if (id != null) {
        _touchLastSeen(id, force: true);
        // Re-seed from the saved record. [connect] already did this for the id
        // the user picked; this covers the paths that never went through it —
        // an OS-level autoConnect recovery, or a rebound id whose record we
        // could not find then. It is only a SEED: a recognised wire byte
        // overrides a stored class every time, never the other way round, which
        // is what heals a record saved wrong while the old fingerprint was
        // guessing. A stored class is consulted ONLY when the byte is absent or
        // unrecognised — that is the case where it is the user's own answer.
        final savedLabel = _devices?.deviceFor(id)?.productClass;
        if (savedLabel != null && savedLabel != ProductClass.unknown) {
          _seedClass = savedLabel;
          if (_seedSource == 'none') _seedSource = 'saved';
        }
      }
      _recomputePackLabel();
    } else if (s == BleLinkState.disconnected) {
      // Read once, up here: the field is cleared further down, and BOTH the
      // FB-52 counter and the FB-53 backoff policy have to see what this
      // attempt actually achieved.
      final reachedConnected = _reachedConnected;
      // FB-72: and WHO ended it, read and spent in the same breath — the flag
      // describes this drop only, and leaving it set would excuse the next one.
      final selfInitiated = _selfInitiatedDrop;
      _selfInitiatedDrop = false;
      // Close out last-seen at the moment the unit stopped being reachable.
      // Without this the stored value would be the moment we CONNECTED, so a
      // device monitored for six hours would report "last seen 6 hours ago"
      // the instant it dropped.
      final gone = _lastSeenDeviceId;
      if (gone != null) _touchLastSeen(gone, force: true);
      _lastSeenDeviceId = null;
      // The 0x38 MAC dies with the link it described. Keeping it as a "last
      // known" would put one unit's address under the next unit's name the
      // moment the user switched devices — see [liveMac].
      _liveMac = null;
      // If the byte never arrived, say so on the way out — otherwise the
      // connections that FAILED to resolve are exactly the ones absent from
      // the measurement, and the distribution reads clean. That includes an
      // attempt that never got as far as `ready`: it reports `ready=never`
      // rather than nothing, because those are a large share of the failures
      // in field logs and dropping them conditions the whole sample on the
      // link having come up at least once.
      _logClassResolve(resolvedMs: null);
      _attemptInFlight = false;
      // FB-52: count a connection that came up and said nothing. Read `_readyAt`
      // BEFORE the line below clears it — that field is the only record that
      // this particular attempt ever reached `ready`.
      //
      // FB-72: "said nothing" means the link went quiet on its own. An attempt
      // WE cut short never got to say anything, which is not the same fact and
      // must not be filed as one — see [_selfInitiatedDrop].
      if (reachedConnected && _readyAt == null && selfInitiated) {
        // Greppable for the same reason the stall line below is: this branch
        // decides that a failure did NOT happen, and a corpus that cannot see
        // it cannot tell a fixed misdiagnosis from a fault that stopped.
        //
        // The run is not cleared either — only `ready` does that. A tap that
        // interrupts round two leaves the count at two, so the unit still owes
        // one genuine silent connection before the card appears.
        _event('setup failure not counted: this drop was ours '
            '(count stays $_setupFailuresSinceReady)');
      } else if (reachedConnected && _readyAt == null) {
        _setupFailuresSinceReady++;
        if (_stalledRun) {
          // Cancel the retry the PREVIOUS failure already armed. Refusing to
          // schedule a new one is not enough — the backoff timer from round two
          // is still pending when round three decides to stop, so without this
          // the app fires one more attempt after telling the user it had given
          // up, and `isRetrying` keeps the spinner on top of the message.
          _reconnectTimer?.cancel();
          // FB-86: whose stall it is. [connectedDeviceId] and not
          // `_ble.connectedDeviceId` — the link has just gone, so only the
          // desired id is left — and not `_setupFailuresDeviceId` either,
          // although that is the run's own key: [connectedDeviceId] is what the
          // screens compared against when this gating was still theirs to do,
          // so using it here is what makes the move exactly behaviour-neutral.
          _setError('gatt_setup_stalled', deviceId: connectedDeviceId);
          // A greppable line, because the copy this drives is meant to become
          // rare: if the disconnect added by FB-51 (e) works, the user stops
          // seeing the message and we lose the only way to count how often the
          // fault still happens. The log has to keep saying it.
          _event('gatt setup stalled: $_setupFailuresSinceReady consecutive '
              'connections reached `connected` but never `ready` '
              '— auto-reconnect stopped');
        }
      }
      _reachedConnected = false;
      _readyAt = null;
      // Drop the settling window + label so the next unit starts clean.
      _packResolver.reset();
      _packLabel = ProductClass.unknown;
      _loggedUnknownStatus.clear();
      // Stop attributing rows to this unit (the disconnect line above is still
      // attributed — it belongs to the connection that just ended).
      _session.end();
      // Unexpected drop while we still want this device → try to reconnect.
      //
      // FB-52 (design 0031 Q3): unless the link has already come up several
      // times and said nothing. Retrying that is not recovery, it is the
      // fourteen-minute loop the field capture recorded — and it costs battery
      // and log volume to learn nothing. The user gets a button instead.
      if (!_manualDisconnect &&
          _settings.autoReconnect &&
          !_stalledRun &&
          !_autoConnectGaveUp &&
          _desiredDeviceId != null) {
        if (wasOnline && Platform.isIOS) {
          // B: iOS hands a dropped HEALTHY link to CoreBluetooth autoConnect for
          // seamless OS-level recovery (no app-level backoff loop). A failed
          // *initial* connect (not wasOnline) still uses the capped backoff path
          // so a stale NSUUID surfaces fast (D.4).
          _armAutoConnect();
        } else if (reachedConnected || _reconnectAttempts > 0) {
          // FB-53: the ladder serves connections that EXISTED. A manual connect
          // that never once reached `connected` has failed at the first step,
          // and the exception path has already put a real reason in
          // `lastError`; wrapping that in 2+4+8+16+30 s of "Reconnecting…
          // (attempt N of 5)" replaces an honest answer in seconds with a
          // wrong-sounding one after a minute and a half. The out-of-range
          // device in `2026.08.03/004` is the case: today ~8 s to a message,
          // and with the reducer fix but no policy change it would have been
          // 108 s.
          //
          // The second term keeps a ladder ALREADY under way moving: a rung
          // that fails also never reaches `connected`, and stopping there would
          // strand the retry sequence after its first attempt.
          _scheduleReconnect();
        }
      }
    }
    _updateWakelock();
    _updateMonitor();
    notifyListeners();
  }

  /// B (iOS): hand reconnection of a dropped healthy link to CoreBluetooth.
  /// `connect(autoConnect: true)` registers a pending connection that the OS
  /// re-establishes the moment the peripheral reappears — seamless, no backoff
  /// loop. Returns immediately; the connectionState stream drives setup.
  void _armAutoConnect() {
    _reconnectTimer?.cancel();
    final id = _desiredDeviceId;
    if (id == null) return;
    if (isDemoDeviceId(id)) return; // design 0097 §2.2 — nothing for the OS to find
    _autoConnectGaveUp = false;
    _event('auto-reconnect: autoConnect armed (iOS)');
    // FB-53: and give it a deadline. See [autoConnectWatchdog] for why an
    // unbounded hand-off only looked safe while the phantom disconnect was
    // silently ending it.
    // FB-66: the timer is the foreground half; the stamp is the deadline. Both
    // are set here so no path can arm one without the other.
    _cancelAutoConnectWatchdog();
    _autoConnectArmedAt = clock.now();
    _autoConnectArmedId = id;
    _autoConnectTimer = Timer(autoConnectWatchdog, _onAutoConnectTimerFired);
    // design 0060 §3.2 — the ONLY place a row is written, and it is written
    // BEFORE the hand-off, not after. `_ble.connect` below is `unawaited`, the
    // process can be reclaimed at any instant from here on, and the whole point
    // of the row is to be older than whatever kills us. Fire-and-forget through
    // [_pending], the same path `_event` uses, so teardown still drains it.
    final repo = _armRepo;
    if (repo != null) {
      _pending.add(repo.write(AutoConnectArm(
        deviceId: id,
        armedAt: _autoConnectArmedAt!,
        appBuild: _appBuild,
        sessionId: _session.sessionId,
      )));
    }
    unawaited(_ble.connect(id, autoConnect: true)
        .catchError((Object e) => _onArmAutoConnectFailed(id, e)));
  }

  /// The hand-off could not even be armed.
  ///
  /// This used to be `.catchError((Object _) {})` — swallowed whole. The cost
  /// was 180 s of a blank screen: `_ble.connect` throwing means its own
  /// teardown emits `disconnected`, and by the time that event reaches
  /// [_onLinkState] the R3 condition is false on BOTH terms — `_reachedConnected`
  /// was cleared by the drop that got us here, and `_reconnectAttempts` is 0
  /// because the hand-off path never touches the ladder. So nothing was
  /// scheduled, nothing was recorded, and the only thing left with an opinion
  /// was a watchdog waiting on a connect that was never registered.
  ///
  /// POLICY: fall back to the ordinary backoff ladder rather than giving up on
  /// the spot. [_armAutoConnect] is reached only from `wasOnline && isIOS` — a
  /// link that was healthy and dropped — which is exactly the population R3
  /// reserves the ladder for, and the population the ladder served on every
  /// other platform all along. The hand-off is PREFERRED over the ladder (see
  /// [autoConnectWatchdog]); a hand-off that does not exist is not something to
  /// prefer. Giving up immediately would make an iOS device the only one that
  /// gets no recovery attempt at all after a drop, on the strength of an error
  /// raised before any attempt was made.
  ///
  /// The watchdog goes first, unconditionally: it is a deadline on a pending
  /// connect, and there is no pending connect. Leaving it armed would fire
  /// `autoconnect_timeout` three minutes into a ladder that has long since
  /// finished, and drop whatever link the ladder had by then established.
  void _onArmAutoConnectFailed(String id, Object error) {
    _cancelAutoConnectWatchdog();
    // Classify before anything else can overwrite it. A radio that went down
    // between the drop and this call explains everything and the ladder is
    // about to fail five times for that one reason; naming it now means the
    // give-up card at the end of the ladder has something true to show.
    final reason =
        connectFailureError(adapter: _adapter, isIOS: Platform.isIOS, error: error);
    // FB-86: `id` is the unit the arm was for, and this method's own guard
    // below re-reads it against `_desiredDeviceId` for the same reason.
    if (reason != null) _setError(reason, deviceId: id);
    _event('auto-reconnect: autoConnect could not be armed '
        '(${reason ?? 'cancelled'}) — falling back to the backoff ladder: $error');
    // The same guards the call site applies, re-read: this runs a microtask
    // later and the user may have moved on.
    if (!_manualDisconnect &&
        _settings.autoReconnect &&
        !_stalledRun &&
        !_autoConnectGaveUp &&
        _desiredDeviceId == id) {
      _scheduleReconnect();
    }
    notifyListeners();
  }

  /// Expose the iOS hand-off to tests.
  ///
  /// The only caller is gated on `Platform.isIOS`, which is false on every test
  /// host, so without this the watchdog — the one thing standing between an
  /// armed autoConnect and a permanently silent "connecting…" — could not be
  /// exercised at all.
  @visibleForTesting
  void armAutoConnect() => _armAutoConnect();

  /// The 180 s timer came due (FB-53). Whether the DEADLINE has passed is a
  /// separate question, and [_checkAutoConnectDeadline] is the one that answers
  /// it (FB-66).
  void _onAutoConnectTimerFired() {
    _autoConnectTimer = null;
    _checkAutoConnectDeadline('timer');
  }

  /// Is the armed autoConnect out of time? Ask the WALL CLOCK, not the timer.
  ///
  /// FB-66 acceptance criterion ①. Called from the two places that can know:
  /// the timer coming due, and the app returning to the foreground. Both go
  /// through here, and neither is trusted about the passage of time — the only
  /// input is `clock.now()` minus [_autoConnectArmedAt].
  ///
  /// [trigger] names the caller and is written into the log, because "the
  /// verdict arrived because the user came back" and "the verdict arrived
  /// because the OS finally ran our timer" are different events that used to be
  /// indistinguishable in a capture.
  void _checkAutoConnectDeadline(String trigger) {
    final armedAt = _autoConnectArmedAt;
    final id = _autoConnectArmedId;
    if (armedAt == null || id == null) return; // not armed / already resolved
    if (_autoConnectGraceTimer != null) return; // a verdict is already pending
    final waited = clock.now().difference(armedAt);
    final remaining = autoConnectWatchdog - waited;
    if (remaining > Duration.zero) {
      // Not due. The timer only ever disagrees with the wall clock when the
      // wall clock moved BACKWARDS under us (NTP, or the user). Re-arm for what
      // the wall clock says is left rather than firing on the timer's word: a
      // clock correction must not be able to shorten the user's 180 s.
      if (trigger == 'timer') {
        _autoConnectTimer?.cancel();
        _autoConnectTimer = Timer(remaining, _onAutoConnectTimerFired);
      }
      return;
    }
    final overshoot = waited - autoConnectWatchdog;
    // Two ways to know this verdict is being reached at a THAW rather than in a
    // running foreground: the timer came due far later than it was set for, or
    // the trigger is a resume, which by definition follows a background window
    // however short. Both mean platform events may be in flight behind us.
    final thawed =
        trigger != 'timer' || overshoot > autoConnectPunctualitySlack;
    if (thawed) {
      // We were frozen across the deadline. Do NOT act on the spot — see
      // [autoConnectThawGrace]. Cancel the timer first: once the grace is
      // running it is the only thing that may reach a verdict.
      _autoConnectTimer?.cancel();
      _autoConnectTimer = null;
      _event('auto-reconnect: autoConnect watchdog woke ${waited.inSeconds}s '
          'into a ${autoConnectWatchdog.inSeconds}s deadline (by $trigger) — '
          'holding ${autoConnectThawGrace.inSeconds}s in case the hand-off is '
          'landing');
      _autoConnectGraceTimer = Timer(autoConnectThawGrace, () {
        _autoConnectGraceTimer = null;
        _onAutoConnectExpired(id, clock.now().difference(armedAt));
      });
      return;
    }
    _autoConnectTimer?.cancel();
    _autoConnectTimer = null;
    _onAutoConnectExpired(id, waited);
  }

  /// The armed autoConnect ran out of time (FB-53 / [autoConnectWatchdog]).
  ///
  /// [waited] is the WALL time actually spent waiting, measured, not assumed —
  /// FB-66 acceptance criterion ③. It is >= [autoConnectWatchdog] and on a
  /// backgrounded iPhone can be several times it.
  void _onAutoConnectExpired(String id, Duration waited) {
    // Anything that made this stale answers for itself: the link came up, the
    // user disconnected, or the user pointed at a different unit.
    if (isOnline || _manualDisconnect || _desiredDeviceId != id) return;
    // FB-66 acceptance criterion ②: `connected` — the hand-off DELIVERED, and
    // the app has not finished setting the link up yet. [_onLinkState] already
    // stands the watchdog down at `connected`, so reaching here in that state
    // means the event landed while this verdict was in flight. Killing the link
    // now is the 10:10:38 field case, where a 502 s-late watchdog cancelled a
    // connection that had arrived 4 ms earlier.
    //
    // ⚠️ This does NOT re-open FB-52. "Came up and never said anything" is
    // still bounded, by a different instrument: `_setupFailuresSinceReady` /
    // [isSetupStalledFor], which counts connections that reached `connected` and
    // left without `ready` and stops the ladder at [maxSetupFailures]. Standing
    // down here hands the episode to that counter, which is exactly what the
    // `connected` branch of [_onLinkState] already does deliberately. What must
    // never happen is both instruments owning the same link at once.
    if (_link == BleLinkState.connected) {
      _event('auto-reconnect: autoConnect watchdog stood down after '
          '${waited.inSeconds}s — the hand-off landed while the verdict was in '
          'flight (link is `connected`; setup is FB-51/FB-52 territory)');
      _cancelAutoConnectWatchdog();
      return;
    }
    // Nothing beyond this point can be undone, so the arm is spent.
    _cancelAutoConnectWatchdog();
    // Set BEFORE dropping the link: the drop below emits `disconnected`, and
    // that is the event that starts the backoff ladder. Giving up must not be
    // the thing that starts trying again.
    _autoConnectGaveUp = true;
    // Its own code, not the ladder's. `reconnect_exhausted` is a count — "five
    // attempts went by without a connection", which is what
    // `disconnectedGaveUpBody` then says on screen. This is one 180 s hand-off
    // to the OS: no attempt of ours was made, none was counted, and reporting
    // it as several would be a claim about work nobody did. It also collapsed
    // two different diagnoses into one string in the field logs — the ladder
    // exhausting says the device refused five connects, the watchdog expiring
    // says the device never advertised at all.
    // FB-86: the unit the hand-off was for. Same id the watchdog armed on.
    _setError('autoconnect_timeout', deviceId: connectedDeviceId);
    // FB-66 acceptance criterion ③: the MEASURED wait, not the constant. This
    // line used to interpolate `autoConnectWatchdog.inSeconds` and so reported
    // `gave up after 180s` for a wait of 935 s — the only instrument this
    // failure has in the field, hard-coded to the answer it was supposed to be
    // measuring. The nominal value is kept alongside it so a capture states
    // both the promise and what was actually delivered.
    _event('auto-reconnect: autoConnect gave up after '
        '${waited.inSeconds}s (deadline ${autoConnectWatchdog.inSeconds}s) with '
        'no `ready` — pending connect cancelled');
    // The first place in this app that actually CANCELS a connect. Everywhere
    // else an abandoned `device.connect()` is simply forgotten: teardown nulls
    // the handle, so the `disconnect()` at the head of the next `connect()`
    // returns early and the old attempt stays in flight inside the plugin.
    // Two of them landing a millisecond apart is on record
    // (`2026-08-01T11:39:36.517/.519`, fbp-code 1 and 10).
    unawaited(_ble.disconnect().catchError((Object _) {}));
    notifyListeners();
  }

  /// Disarm every part of the watchdog at once.
  ///
  /// FB-66 turned "the watchdog" from one timer into three pieces of state, and
  /// they must go together — a stamp left behind would let the next resume
  /// deliver a verdict on an episode that is over, and a grace timer left
  /// behind would deliver one after the link came back. Every existing caller
  /// (`connected`, `ready`, `connect`, `disconnect`, arming failure, `dispose`)
  /// gets the whole disarm without changing.
  /// design 0060 §3.2 adds a fourth piece — the persisted row — and hangs its
  /// deletion here and NOWHERE else. FB-66 had already funnelled all six
  /// cancellation points (`connected`, `ready`, `connect`, `disconnect`, arming
  /// failure, `dispose`) through this one function, so one line covers all six
  /// and no seventh can be forgotten.
  ///
  /// ⚠️ `dispose()` deleting the row is DELIBERATE and is the owner's ruling (c)
  /// of 2026-08-13 in code form. `dispose` running at all means the app got a
  /// turn to converge — an ordinary close, a hot restart, a test teardown —
  /// whereas iOS reclaiming a suspended process calls nothing, which is exactly
  /// the case FB-67 is about. So a row that survives is a row nobody was given
  /// the chance to delete. The cost is that a user force-quitting by swipe gets
  /// no reconciliation IF that path runs `dispose`; we cannot tell a swipe from
  /// a reclaim, and this puts the ambiguity on the under-report side.
  void _cancelAutoConnectWatchdog() {
    _autoConnectTimer?.cancel();
    _autoConnectTimer = null;
    _autoConnectGraceTimer?.cancel();
    _autoConnectGraceTimer = null;
    // Read BEFORE the fields are cleared. Either half is a reason for a row to
    // exist: this process armed one, or the previous one did and this launch
    // has not finished reconciling it. Neither ⇒ there is nothing on disk and
    // the delete would be pure I/O on a path that runs on every connect,
    // disconnect and `ready`.
    final mayHaveRow = _autoConnectArmedId != null || _restoredArm != null;
    _autoConnectArmedAt = null;
    _autoConnectArmedId = null;
    _adoptedRestoreId = null;
    if (mayHaveRow) _clearArmRow();
  }

  void _clearArmRow() {
    final repo = _armRepo;
    if (repo != null) _pending.add(repo.clear());
  }

  /// Hand this controller the armed autoConnect the PREVIOUS process left
  /// behind (design 0060 §3.3). Called once, by `AppServices.create`.
  ///
  /// 🔑 The judgement is simpler than it looks, and the simplification is the
  /// heart of design 0060: **a pending connect dies with the process that
  /// registered it**, so whether `armed_at` is older than the 180 s watchdog is
  /// irrelevant to "did it converge?". Any surviving row is an unconverged
  /// hand-off. The deadline only decides what number goes in the log line.
  ///
  /// Three defences keep a SUCCESS from being reported as a failure:
  ///
  ///  * **(a)** the previous process already deleted the row on every ordinary
  ///    convergence — [_cancelAutoConnectWatchdog] covers all six exits;
  ///  * **(b)** a row that IS here is not reported at once. It is held for
  ///    [coldReconcileGrace], because CoreBluetooth state restoration delivers
  ///    the link at the very launch it caused (design 0060 §3.7 #1) — without
  ///    this window, every time restoration works, this would say it had not;
  ///  * **(c)** and only the SAME unit absorbs it. A user who cold-starts and
  ///    connects to a different device has not closed the previous hand-off.
  ///
  /// [arm] null is the ordinary case and must stay completely free of side
  /// effects: it runs inside every `AppServices.create`, of which the suite has
  /// 37 (design 0060 §6 R4).
  void restoreArm(AutoConnectArm? arm) {
    if (arm == null) return;
    final waited = clock.now().difference(arm.armedAt);
    if (waited > coldReconcileMaxAge) {
      // Logged, then dropped. An account of yesterday is not an account.
      _event('cold-start: discarding an autoConnect armed ${waited.inSeconds}s '
          'ago for ${shortDeviceHash(arm.deviceId)} — older than the '
          '${coldReconcileMaxAge.inHours}h limit');
      _clearArmRow();
      return;
    }
    _restoredArm = arm;
    _coldReconcileTimer = Timer(coldReconcileGrace, _onColdReconcileExpired);
    _adoptRestoredArm(arm);
  }

  /// Take over the hand-off the reclaimed process registered (design 0060
  /// §3.7 #1) — the ONE exception to "a cold start does not connect on its own",
  /// and the thing that makes state restoration usable at all.
  ///
  /// 🔴 THE FAILURE THIS EXISTS TO PREVENT. Our `connectionState` subscription
  /// is created inside `BleService.connect()` and nowhere else
  /// (`ble_service.dart`, `device.connectionState.listen(...)` beside the
  /// `_LinkState` it belongs to). A link CoreBluetooth restores never goes
  /// through that call, so it would arrive with no subscriber: `_current` null,
  /// `linkState` never moving off `disconnected`, GATT setup never run — a
  /// connection that exists on the radio and carries no data, which is a worse
  /// outcome than not reconnecting at all. Re-issuing our own connect is what
  /// builds the subscription the restored link needs.
  ///
  /// It is an ADOPTION, not a new attempt: the OS has already been asked to
  /// reconnect this unit and may already have done it. `autoConnect: true` is
  /// therefore the right form — no timeout, no ladder, no MTU — and it is also
  /// the form that is harmless if the peripheral is nowhere near.
  ///
  /// ⚠️ Idempotency is ASSUMED, not verified. The plugin's `willRestoreState:`
  /// re-issues `connectPeripheral` for a restored-but-disconnected peripheral
  /// and replays `didConnect` for one already up; what a second `connect()` from
  /// us does on top of either is not answerable from the source, and no host
  /// test can raise the event. Design 0060 Q2 / Phase 3 R1 is the device check —
  /// look for duplicate `link: connected` or an odd `sub=` in `conn-state:`.
  ///
  /// No watchdog is armed here, deliberately. This is not a fresh 180 s promise;
  /// it is the tail of one made by a process that no longer exists, and
  /// [_coldReconcileTimer] is already the deadline on what THIS launch does
  /// about it.
  void _adoptRestoredArm(AutoConnectArm arm) {
    final id = arm.deviceId;
    // The target, so the ordinary machinery treats this as the unit we want:
    // without it a drop after a SUCCESSFUL adoption would find
    // `_desiredDeviceId == null` and re-arm nothing, quietly re-opening FB-67
    // for the very link restoration just gave back. It does not start a ladder
    // — that path additionally requires `reachedConnected` or an attempt count,
    // both zero here.
    _desiredDeviceId = id;
    _adoptedRestoreId = id;
    _event('restore: adopting ${shortDeviceHash(id)} — re-registering the '
        'pending connect the previous process left behind');
    unawaited(_ble.connect(id, autoConnect: true).catchError((Object e) {
      // Nothing to escalate to. The reconciliation window is still running and
      // will report the episode unresolved on its own; a failure here only
      // means the OS would not take the hand-off back.
      _event('restore: adopting ${shortDeviceHash(id)} failed: $e');
    }));
  }

  /// Defences (b) + (c): this launch reached the very unit the last one was
  /// waiting for, so the hand-off converged after all. Silent by construction —
  /// the log says so and nothing else happens.
  void _absorbColdArm() {
    final arm = _restoredArm;
    if (arm == null) return;
    // `_ble.connectedDeviceId`, not `connectedDeviceId`: the getter falls back
    // to `_desiredDeviceId`, which is the unit we ASKED for. Absorbing an
    // episode requires the link we actually hold.
    if (_ble.connectedDeviceId != arm.deviceId) return;
    _restoredArm = null;
    _coldReconcileTimer?.cancel();
    _coldReconcileTimer = null;
    final waited = clock.now().difference(arm.armedAt);
    _event('cold-start: the autoConnect armed ${waited.inSeconds}s ago for '
        '${shortDeviceHash(arm.deviceId)} converged at `${_link.name}` after '
        'the restart — nothing to report');
    _clearArmRow();
  }

  /// The window closed with no link to the armed unit. Say so, once, in the
  /// diagnostic log — and NOWHERE else (owner's ruling 2026-08-13:
  /// 「只要寫log, 顯示在ui要幹麻？」). No gaveUp code, no `_lastError`, no
  /// `notifyListeners()`: the episode being reported is over, the user has
  /// nothing to do about it, and the connection they are looking at right now
  /// reports its own state through FB-52/FB-66 exactly as before.
  void _onColdReconcileExpired() {
    _coldReconcileTimer = null;
    final arm = _restoredArm;
    if (arm == null) return;
    _restoredArm = null;
    final waited = clock.now().difference(arm.armedAt);
    final by = arm.appBuild;
    final provenance =
        (by == null || by == _appBuild) ? '' : ' (armed by $by)';
    _event('cold-start: the autoConnect for ${shortDeviceHash(arm.deviceId)} '
        'did not converge — armed ${waited.inSeconds}s ago$provenance, and no '
        'link to it inside ${coldReconcileGrace.inSeconds}s of this launch');
    // Do NOT delete a row this episode no longer owns. A drop inside the window
    // can arm a FRESH hand-off (to another unit, or to this one after a
    // connect), and that row belongs to a live deadline — deleting it here
    // would recreate FB-67 for the very episode currently in flight.
    if (_autoConnectArmedId == null) _clearArmRow();
  }

  void _scheduleReconnect() {
    // FB-53: idempotent. A failed rung used to schedule the next one from TWO
    // places — here, reached via the `disconnected` the failure emits, and the
    // timer callback's own `catch` — so one failure burned two rungs. Worse,
    // the second call arrived while the first had already armed the timer and
    // the old first line of this method was `_reconnectTimer?.cancel()`: the
    // reschedule silently killed the retry it was supposed to be adding.
    // `2026.08.03/004` has the ladder dying at rung 3 twice (20:33:14.28,
    // 20:33:49.95) and no `auto-reconnect gave up` line in either 08-03
    // episode — the file's only three are 08-01 rolling residue — while the
    // user was told "attempt 3 of 5".
    //
    // Returning rather than re-arming is the right way round: a pending retry
    // is already the answer to "come back later", and the caller that wants an
    // EARLIER one does not exist.
    if (_reconnectTimer?.isActive ?? false) return;
    final id = _desiredDeviceId;
    if (id == null) return;
    // D.4: cap the auto-reconnect loop. A stale (iOS) id never resolves, so an
    // uncapped loop would re-arm forever; after [maxReconnectAttempts] we give
    // up and surface a real error within seconds.
    if (_reconnectAttempts >= maxReconnectAttempts) {
      // The final failure reaches here TWICE — once via the `disconnected` it
      // emits, once via the timer callback's own catch — and unlike a mid-run
      // rung there is no armed timer for the guard above to see. One episode,
      // one line: `ready` and a manual connect are the only things that clear
      // `reconnect_exhausted`, so within an episode the sentinel is exact.
      // The sentinel is read per-unit too: `id` is the ladder's target, and the
      // "one episode, one line" guarantee below is about THAT unit's episode.
      if (lastErrorFor(id) != 'reconnect_exhausted') {
        _setError('reconnect_exhausted', deviceId: id);
        _event('auto-reconnect gave up after $_reconnectAttempts attempts '
            '(stale device?)');
        // A service held through the ladder (2026.11.12/005) ends with it.
        _updateMonitor();
        notifyListeners();
      }
      return;
    }
    final delay = reconnectBackoff(_reconnectAttempts);
    _reconnectAttempts++;
    _reconnectTimer = Timer(delay, () async {
      if (_manualDisconnect ||
          !_settings.autoReconnect ||
          _desiredDeviceId != id ||
          _link != BleLinkState.disconnected) {
        return;
      }
      try {
        await _ble.connect(id);
      } catch (_) {
        // Will surface another disconnected event; back off by rescheduling
        // (capped + exponentially delayed above).
        if (!_manualDisconnect && _settings.autoReconnect) {
          _scheduleReconnect();
        }
      }
    });
  }

  /// Status bytes already reported this connection, so an unrecognised one is
  /// logged once rather than every second.
  final Set<int> _loggedUnknownStatus = <int>{};

  /// Is this frame from the link we are currently asking for?
  ///
  /// 🔴 FB-88 / design 0078. Switching from unit A to unit B replaces the
  /// target SYNCHRONOUSLY in [connect] (`_desiredDeviceId`, `_expectedMac`) and
  /// then tears A's link down ASYNCHRONOUSLY; A keeps sending for the length of
  /// that teardown — 49 ms and 3,240 ms in the two field captures — so A's
  /// frames arrive while B is the yardstick. Six device switches in
  /// `2026.08.18/008` produced two `wrong_device` drops that way, one of them
  /// 20 ms after the tap, which is less time than a BLE connect plus service
  /// discovery plus a `0x38` read physically takes. The unit was never wrong;
  /// the frame was never B's.
  ///
  /// TWO ways of saying "I cannot tell", and BOTH let the frame through:
  ///
  /// * **G2 — the sample does not say (`deviceId == null`).** Every sample a
  ///   test builds by hand is like this, and 45 test files publish samples on
  ///   their own stubbed `telemetry` stream. Dropping those would break them in
  ///   BEHAVIOUR rather than at compile time, which is the worse of the two
  ///   failure modes by a distance — a suite that still passes while testing
  ///   nothing. This is not the gate being lenient: the real transport stamps
  ///   every frame it publishes (`ble_service.dart`, `_onNotify`), and that is
  ///   pinned by its own guard test rather than left to trust, which is the
  ///   price of letting null through here.
  /// * **G3 — we have no target (`_desiredDeviceId == null`).** [disconnect]
  ///   clears it, so a frame still in flight after a manual disconnect has
  ///   nothing to be compared with. Refusing it would be a guess, and the
  ///   guard's whole point is to stop guessing about attribution.
  ///
  /// G3, on WHICH target: `_desiredDeviceId`, not `_ble.connectedDeviceId` and
  /// not `_expectedMac`.
  ///
  /// * `_desiredDeviceId` is written synchronously by [connect] before it
  ///   awaits anything, so throughout the whole teardown window it already
  ///   names B — which is exactly the interval that needs an answer. It is also
  ///   the id [_adoptRestoredArm] sets when iOS hands a restored link back, so
  ///   the cold-start path is covered rather than left fail-open.
  /// * `_ble.connectedDeviceId` would REPRODUCE the bug rather than catch it.
  ///   It reads `_current?.device?.remoteId`, and `BleService.connect` awaits
  ///   the platform disconnect of the previous link BEFORE it re-points
  ///   `_current` — so for the whole teardown window the service still answers
  ///   with A, the very unit whose frames need refusing. (Once `_teardown`
  ///   nulls `device` it answers null instead, which fails open. It is never
  ///   the id we want, in either phase.) Pinned by T2b.
  /// * `_expectedMac` is the wire address, a different namespace from the
  ///   platform id the frame is stamped with (an NSUUID on iOS), and it is the
  ///   yardstick this gate exists to protect. Comparing against it would be
  ///   circular.
  bool _sampleIsFromCurrentLink(TelemetrySample s) {
    final from = s.deviceId;
    // G2 — see above. Absence of a claim is not a claim of absence.
    if (from == null) return true;
    final want = _desiredDeviceId;
    // G3 — nothing to compare against.
    if (want == null) return true;
    if (from == want) {
      _foreignFrameFrom = null;
      return true;
    }
    // Once per run, not once per frame (see [_foreignFrameFrom]). Filed under
    // the unit we ASKED for, matching how every other line in this controller
    // is scoped; both ids are hashed because a diagnostic line is exported
    // material (design 0027 §3.1).
    if (_foreignFrameFrom != from) {
      _foreignFrameFrom = from;
      _event(
          'telemetry from ${shortDeviceHash(from)} ignored: this link is '
          '${shortDeviceHash(want)} — the previous connection is still '
          'tearing down (FB-88)',
          deviceId: want);
    }
    return false;
  }

  void _onTelemetrySample(TelemetrySample s) {
    // 🔴 FB-88 / design 0078 (G1). THE FIRST LINE, before anything at all is
    // read off this sample. Everything below attributes the frame to the link
    // we believe we hold — the pack-class resolver, the pack label, the ongoing
    // notification's reading line, the capacitor status log, and only THEN the
    // identity check (with `liveMac` and the four persistence calls behind it)
    // — so a gate placed anywhere further down would leave four consumers
    // already fed. The comment on `_verifyIdentity` says "before anything is
    // attributed to this link"; it was true only of what sits beneath it, and
    // this is what makes it true of the whole method.
    if (!_sampleIsFromCurrentLink(s)) return;
    // The link answered — whatever the resume probe was waiting for, it came.
    _resumeProbeTimer?.cancel();
    _resumeProbeTimer = null;
    final sawBefore = _packResolver.sawDeviceType;
    _packResolver.observe(s);
    // The class-resolve line fires on the FIRST device-type byte of the
    // connection, and only then.
    if (!sawBefore && _packResolver.sawDeviceType) {
      _logUnrecognisedDeviceType();
      final since = _readyAt;
      _logClassResolve(
        resolvedMs:
            since == null ? null : DateTime.now().difference(since).inMilliseconds,
      );
    }
    _recomputePackLabel();
    _updateNotificationBody(s);
    _logUnknownCapacitorStatus(s);
    // design 0068 (C): before anything is attributed to this link, ask whether
    // it is the link we were asked for — and ACT on the answer.
    //
    // 🔴 2026-12-24 review. The verdict used to be computed and then ignored:
    // the four writes below ran on the very sample that had just been judged
    // to come from the wrong machine. The drop the mismatch starts is
    // asynchronous, and until the transport's teardown nulls the device,
    // `_ble.connectedDeviceId` still answers with the SAVED id — so the wrong
    // unit's MAC went onto the saved record (`setIdentity` overwrites on any
    // difference), with its class, its reading and its facts. The next
    // connect then measured the wire against that overwritten MAC and said
    // `verified`: the guard stopped the first connection to the wrong machine
    // and waved the second one through. Every later frame of the teardown
    // window was the same write again (G3 lets them past once [disconnect]
    // has cleared the target), so the latched verdict is checked here too.
    // `liveMac` sits behind the same line: it is "the address of the unit we
    // are looking at", and this is not that unit.
    if (!_verifyIdentity(s)) return;
    _observeLiveMac(s);
    final id = _ble.connectedDeviceId;
    if (id != null) {
      // Every frame proves the unit is still alive, so last-seen advances with
      // the data rather than sitting at the connect time. The sample is right
      // here, so the stored value and the stored age come from the same
      // instant. See [_touchLastSeen].
      _touchLastSeen(id, value: s.pvlt, soc: s.socPercent);
      _persistIdentity(id, s);
      _persistFacts(id, s);
      _persistProductClass(id);
    }
  }

  /// Persist the unit's own BLE address (0x38 MAC) and full serial onto its
  /// saved record the first time each is seen (design 0027 §3.2). The MAC is
  /// the stable cross-platform identity; the serial is the human-readable one.
  ///
  /// [DeviceController.setIdentity] already no-ops when the values are unchanged
  /// or the device is not saved, so this can be called on every telemetry
  /// sample without spamming the DB.
  ///
  /// 🔴 CLEAN-ROOM: only the RAW values are stored, internally. Nothing here
  /// exports them — the export path hashes the MAC (design 0027 §3.1).
  void _persistIdentity(String id, TelemetrySample s) {
    final write = _devices?.setIdentity(id, mac: s.mac, serial: s.fullSerial);
    if (write != null) _pending.add(write);
  }

  /// Persist the resolved product class onto the unit's saved record, so the
  /// next connect can route before its device-type byte has had time to arrive.
  /// This write is also the SELF-HEAL: a unit stored as the wrong class back
  /// when the fingerprint was guessing gets corrected the moment its wire byte
  /// arrives — the user does not have to fix it by hand, and neither does a
  /// record already saved as `unknown` by the defect described below.
  ///
  /// The sibling of [_persistIdentity], and called for the same reason:
  /// [DeviceController.setProductClass] already no-ops when the value is
  /// unchanged or the device is not saved, so this can run on every telemetry
  /// sample without spamming the DB. It used to live behind
  /// [_recomputePackLabel]'s change gate, and that is what made a freshly saved
  /// unit invisible on the home surface: the naming dialog opens at `connected`
  /// and the class resolves ~3 s later at `ready`, so the one write this
  /// controller ever attempted landed on a record that did not exist yet, and
  /// the gate suppressed every retry for the rest of the connection.
  ///
  /// 🔴 [PackClassResolver.label] ONLY — the wire byte, else the user's
  /// explicit choice for a byte we do not recognise. NEVER `_packLabel`, which
  /// falls back to the saved-record seed: that seed came out of this very
  /// record, so writing it back is a pointless round-trip, and on a REBOUND iOS
  /// id it would be worse than pointless — it would stamp one device's class
  /// onto another's row (FB-25's failure mode, from the other direction).
  void _persistProductClass(String id) {
    final next = _packResolver.label;
    if (next == ProductClass.unknown) return;
    final write = _devices?.setProductClass(id, next);
    if (write != null) _pending.add(write);
  }

  /// Cache what this unit just said about itself, named or not (design 0057
  /// §4.2).
  ///
  /// The sibling of [_persistIdentity], and the difference between them is the
  /// whole point of design 0057: that one writes onto a SAVED record and quietly
  /// does nothing when there is none, which is how an unnamed capacitor's
  /// export came to state its permanent, unmeasurable `0.0 A` as a measurement.
  /// This one always writes. For a saved unit the two now record the same facts
  /// in two places, deliberately — §4.5 leaves the duplicate columns on
  /// `saved_devices` alone, because removing them would move a read that
  /// routing performs.
  ///
  /// 🔴 The class comes from [PackClassResolver.deviceClass] — the `0x10` byte
  /// and nothing else. NOT `label` (which includes the user's manual pick) and
  /// NOT [resolvedClass] (which includes the saved-record seed). A guess stored
  /// in a table called `device_facts` would be read back later as an
  /// observation, and on a rebound iOS id the seed belongs to another unit
  /// entirely — the FB-25 shape, which is why [_recomputePackLabel] guards its
  /// own write the same way.
  void _persistFacts(String id, TelemetrySample s) {
    final facts = _facts;
    if (facts == null) return;
    final advertised = _ble.connectedDeviceName;
    final wireClass = _packResolver.deviceClass;
    _pending.add(facts.record(
      id,
      name: advertised.isEmpty ? null : advertised,
      productClass: wireClass == ProductClass.unknown ? null : wireClass,
      mac: s.mac,
      serial: s.fullSerial,
    ));
  }

  /// Keep the `0x38` MAC in memory for the live link (design 0055 §7 Q2).
  ///
  /// Separate from [_persistIdentity] on purpose, and NOT behind its
  /// `connectedDeviceId != null` gate: that gate belongs to a database write
  /// keyed by the platform id, while this value describes the LINK that
  /// produced the sample. It also has to work where the write does not —
  /// `setIdentity` no-ops on a device with no saved record, which is exactly
  /// the device whose identity is hardest to show.
  ///
  /// A sample without `0x38` leaves it alone rather than clearing it: the
  /// selector is not on every frame, and clearing on absence would flicker the
  /// subtitle between the address and "no advertised name" at frame rate.
  void _observeLiveMac(TelemetrySample s) {
    final mac = s.mac;
    if (mac == null || mac.isEmpty || mac == _liveMac) return;
    _liveMac = mac;
    notifyListeners();
  }

  /// Two MACs, one machine? Compared case-insensitively and trimmed, because
  /// the two sides reach us by different routes — one off the wire now, one out
  /// of SQLite from an earlier build — and `0x38` is ASCII text (§8.2.3), not
  /// bytes.
  static bool sameMac(String a, String b) =>
      a.trim().toUpperCase() == b.trim().toUpperCase();

  /// Is the unit that just answered the unit the user asked for? (design 0068 C)
  ///
  /// 🔴 WHY THIS EXISTS. On iOS the saved id can be REBOUND to another unit
  /// advertising the same name, and same-name units are not hypothetical: two
  /// capacitors both advertise `RCE-SCAP_II` and `2026.08.14/004` §5 S1 is a
  /// wire-level capture of the app connecting to the wrong one of them, three
  /// times, reaching `ready` each time. `saved_device.dart` states the cost of
  /// that in its own comment — *"silent, and indistinguishable afterwards"*.
  /// This is what stops it being silent.
  ///
  /// 🔑 The check has to live HERE and not in the scan, and that is the whole
  /// shape of design 0068: iOS hands an app no MAC before a connection and the
  /// advertisement carries no identity at all — no serial, no address, just a
  /// name that does not distinguish two units and five bytes of live
  /// measurement (`docs/knowledges/advertisement-payload.md`, two captures, six
  /// units). `0x38` is the first moment identity exists, so it is the first
  /// moment it can be checked.
  ///
  /// ⚠️ It cannot protect a FIRST connect: with no stored MAC there is no
  /// yardstick, only something to learn. That is a property of the problem.
  ///
  /// The drop goes through [disconnect] rather than `_ble.disconnect()` on
  /// purpose: that one sets `_manualDisconnect` and clears the desired id, so
  /// the ladder and the iOS autoConnect hand-off do not immediately reconnect
  /// us to the very unit we just rejected. It leaves [_lastError] standing —
  /// which is the behaviour FB-87 ② deliberately keeps.
  /// design 0077 §6.2 — the six preconditions, then re-key the saved record.
  ///
  /// Called only from the verified branch of [_verifyIdentity], which is
  /// already R2 (a `0x38` arrived), R3 (it matched) and R4 (there was something
  /// to match it against — a record with no stored MAC never reaches there).
  /// What is left here is R1, R5 and R6.
  ///
  /// 🔴 **R4 is why a first-time device is never rebound, and that is a ruling,
  /// not an oversight** (Q2). Those units keep the FB-93 symptom. The
  /// alternative is re-keying on the strength of a name two units share — which
  /// is FB-25, and it moved a unit's history onto another one.
  ///
  /// ⚠️ Fire-and-forget: this runs on the ~5 Hz telemetry path and must not
  /// hold it. A failed transaction leaves the record on its old id, which is
  /// today's behaviour — the symptom, not a new failure.
  void _maybeRebindSavedRecord(String wireMac) {
    if (_rebindAttempted) return; // R6
    // R1 — only a rebind needs re-keying. `_requestedDeviceId` is non-null
    // exactly when the id we dialled differs from the one the user's record is
    // keyed by, which is the definition of the situation FB-93 describes.
    final asked = _requestedDeviceId;
    final dialled = _ble.connectedDeviceId ?? _desiredDeviceId;
    if (asked == null || dialled == null || asked == dialled) return;
    final devices = _devices;
    if (devices == null) return;
    _rebindAttempted = true;
    // 0077 §6.4 — the audit line goes out BEFORE the write, because a field
    // log is the only thing that can ever say whether a rebind was right, and
    // there has been exactly one rebind in the whole corpus to learn from.
    // Hashed, like every other id on this path (design 0027 §3.1).
    _event(
        'rebind: re-keying saved record ${shortDeviceHash(asked)} '
        '-> ${shortDeviceHash(dialled)} (wire mac ${shortDeviceHash(wireMac)} '
        'matched the stored one)',
        deviceId: asked);
    unawaited(devices.rebind(asked, dialled).then((ok) {
      if (ok) _rebindSelfCheck(asked, dialled);
      if (!ok) {
        // R5 lost a race, or the record went away. Say so — a silent no-op
        // here would leave the log claiming a rebind that never happened.
        _event('rebind: not applied (target id already saved, or record gone)',
            deviceId: asked);
      }
    }).catchError((Object e) {
      _event('rebind failed: $e', deviceId: asked);
    }));
  }

  /// The design 0068 (C) check itself; the reasoning is in the comment above
  /// [_maybeRebindSavedRecord], which it shares.
  ///
  /// Returns false when this link has been judged to be the WRONG unit —
  /// on this sample or an earlier one — and true otherwise, "cannot tell"
  /// included. False means nothing from this link may be attributed to the
  /// record it was dialled under (2026-12-24 review); [_identity] is reset only
  /// by [connect], so the answer holds for the whole teardown window.
  bool _verifyIdentity(TelemetrySample s) {
    if (_identity == IdentityVerdict.mismatch) return false;
    final expected = _expectedMac;
    final actual = s.mac;
    // The two "cannot tell" cases, and they stay [IdentityVerdict.unchecked]
    // rather than becoming a weak pass (design 0078 Q4): no yardstick on the
    // saved record, and no `0x38` on this frame. A reader of [identityVerdict]
    // must be able to tell "shown to be the right unit" from "never asked".
    if (expected == null || expected.isEmpty) return true;
    if (actual == null || actual.isEmpty) return true;
    if (sameMac(expected, actual)) {
      // 🆕 design 0078 Q4 — the POSITIVE signal, the whole of what this case
      // adds. Previously this was a bare `return` and the absence of a mismatch
      // was the only trace, which is why nothing could act on verification.
      //
      // ⚠️ No `notifyListeners()` here, deliberately: Q4 asks for a new SIGNAL
      // and explicitly not for a behaviour change, and this method runs at
      // ~5 Hz on a path that already notifies when it has something to say. The
      // consumer that wants this on screen is FB-93 (design 0077 Q1); it can
      // add the notification together with the surface that reads it.
      _identity = IdentityVerdict.verified;
      // 🆕 design 0077 Q1 (FB-93) — the consumer design 0078 Q4 was written for.
      // THIS INSTANT AND NO OTHER: not `connect()` returning, not `ready`, not
      // "no mismatch so far". The first three all sit inside or before the race
      // window §5 describes; this one is the only moment the app holds a
      // hardware address off the wire and has compared it with the one it
      // stored.
      _maybeRebindSavedRecord(actual);
      return true;
    }
    _identity = IdentityVerdict.mismatch;
    // Filed under what the USER asked for — the saved record's id, which is the
    // id their screen is keyed by. Filing it under the id we dialled would put
    // the report on a unit they never chose (FB-87 ①).
    final asked = _requestedDeviceId ?? _desiredDeviceId;
    // Both addresses hashed, like every other id in this log: the export path
    // hashes MACs (design 0027 §3.1) and a diagnostic line is exported material.
    _event(
        'identity mismatch: saved record says ${shortDeviceHash(expected)}, '
        'wire says ${shortDeviceHash(actual)} — dropping the link',
        deviceId: asked);
    _setError('wrong_device', deviceId: asked);
    // 2026-12-24 review: and the link's last-seen stamp is not closed out on
    // the saved record either. `ready` opened it under the dialled id before
    // anyone knew which unit had answered; the `disconnected` branch closes
    // whatever [_lastSeenDeviceId] names, and "last seen now" is a claim about
    // a machine we have just shown was not there.
    _lastSeenDeviceId = null;
    unawaited(disconnect().catchError((Object _) {}));
    notifyListeners();
    return false;
  }

  /// Name a device-type byte this build does not map, the moment it arrives.
  ///
  /// The class is read off the wire and never inferred, so a byte nobody has
  /// captured yet routes to "unclassified" by design. The cost is that we only
  /// find out a new generation exists when an owner describes the screen. That
  /// is how 0x18 was found: three units of a super-capacitor generation had
  /// been answering it for weeks, and what surfaced it was a person saying
  /// their capacitor was being offered 解除斷電.
  ///
  /// The disconnect-time `class-resolve:` line already carries the byte, but it
  /// renders `class=0x19` exactly like `class=0x17` — a reader has to know the
  /// mapped set by heart to spot which one is news. This says it in words, at
  /// the moment it happens, so a text search over any exported log finds it.
  ///
  /// On the always-on event path, deliberately: the raw-packet log is OFF by
  /// default and a capture that arrived with it off is precisely how one of
  /// these units produced zero decodable frames. Fires once per connection —
  /// it hangs off the first device-type byte, same trigger as `class-resolve:`.
  void _logUnrecognisedDeviceType() {
    final dt = _packResolver.observedDeviceType;
    if (dt == null) return;
    if (ProductClass.fromDeviceType(dt) != ProductClass.unknown) return;
    final hex = '0x${dt.toRadixString(16).toUpperCase().padLeft(2, '0')}';
    _event('device-type byte not recognised: $hex '
        '— shown as unclassified; this build maps '
        '0x02 (battery), 0x17/0x18 (capacitor), 0x12/0x14 (black box), '
        '0x22 (power bank)');
  }

  /// Record an unrecognised capacitor status byte to the diagnostic log.
  ///
  /// The dashboard deliberately shows plain language and NOT the raw byte (the
  /// app's readers are vehicle owners, not reverse engineers). But that byte is
  /// still the only lead we have on capacitor fault codes, so it has to survive
  /// somewhere — and it cannot rely on the raw-packet log, which is OFF by
  /// default. This uses the always-on event path instead, so the value reaches
  /// us from any user who exports a log.
  ///
  /// Logged once per distinct value per connection: the frame repeats every
  /// second and a flood would push the useful lines out of the 5 MB budget.
  void _logUnknownCapacitorStatus(TelemetrySample s) {
    if (_packLabel != ProductClass.supercapacitor) return;
    final mode = s.mode;
    if (mode == null || mode == CapacitorStatus.healthy) return;
    // FB-102. The self-check bytes are NAMED now, so they are not leads and
    // must not be filed as "not recognised" — that line in an exported log is
    // what sent a working unit's owner looking for a fault.
    if (CapacitorStatus.isSelfCheck(mode)) return;
    if (CapacitorStatus.isSelfCheckFailed(mode)) return;
    if (!_loggedUnknownStatus.add(mode)) return;
    _event('capacitor status byte not recognised: 0x'
        '${mode.toRadixString(16).toUpperCase().padLeft(2, '0')} '
        '(known healthy = 0x'
        '${CapacitorStatus.healthy.toRadixString(16).toUpperCase().padLeft(2, '0')})');
  }

  /// How often a live connection rewrites `last_seen`.
  ///
  /// Telemetry arrives at ~5 Hz; writing every frame would be ~18,000 DB
  /// updates an hour for a field that is only ever rendered as "x minutes ago".
  /// One minute is finer than the coarsest bucket that display uses.
  static const Duration lastSeenInterval = Duration(minutes: 1);

  DateTime? _lastSeenWrittenAt;
  String? _lastSeenDeviceId;

  /// Advance the saved unit's `last_seen`, at most once per
  /// [lastSeenInterval] unless [force]. The forced calls are the two that must
  /// not be dropped: the opening stamp, and the final one at disconnect.
  ///
  /// [value] rides along on the telemetry-driven calls, and it has to.
  ///
  /// 🔴 `last_value` used to be written in exactly ONE place — `saveNew`, when
  /// the unit was first named — while `last_seen` advanced every minute of
  /// every session. The two are rendered as a single sentence
  /// ("12.6 V · 3 minutes ago"), so the pair drifted apart silently: the age
  /// was current and the number could be weeks old. Design 0046 promoted that
  /// sentence from an 11 pt meta line in a bottom sheet to the headline of the
  /// default home page, and then wrote an invariant on top of it (T-new-3, "a
  /// number never appears without its age") — which the code satisfied to the
  /// letter while telling the user something false.
  ///
  /// Writing both together costs nothing: this method is already throttled to
  /// [lastSeenInterval], so it is one extra column on a write that was
  /// happening anyway. The forced calls pass null, and `DeviceRepo.touch`
  /// omits a null rather than clearing the column — a disconnect must not
  /// erase the last thing we knew.
  void _touchLastSeen(String id,
      {bool force = false, double? value, int? soc}) {
    final now = DateTime.now();
    final last = _lastSeenWrittenAt;
    if (!force &&
        id == _lastSeenDeviceId &&
        last != null &&
        now.difference(last) < lastSeenInterval) {
      return;
    }
    _lastSeenWrittenAt = now;
    _lastSeenDeviceId = id;
    final touch =
        _devices?.touch(id, lastSeen: now, lastValue: value, lastSoc: soc);
    if (touch != null) _pending.add(touch);
  }

  /// Recompute the cosmetic pack label and notify only on a real change (the
  /// settling window and the user's choice each flip at most once per session).
  ///
  /// The early return is a NOTIFICATION throttle and nothing else. Persisting
  /// the class used to hang off it too, and that gate is wrong for a write: on
  /// a first connect the class resolves while the naming dialog is still up, so
  /// [DeviceController.setProductClass] no-opped on a record that did not exist
  /// yet — and the gate then guaranteed no later sample would try again, which
  /// left the unit stored as `unknown` until the NEXT connect. The write lives
  /// in [_persistProductClass] now, called per sample like its two neighbours.
  void _recomputePackLabel() {
    // Wire byte, else the user's choice, else the saved-record seed. The seed
    // ranks LAST here on purpose: an explicit choice the user just made about
    // the unit in front of them beats a class we restored from storage.
    var next = _packResolver.label;
    if (next == ProductClass.unknown) next = _seedClass;
    if (next == _packLabel) return;
    _packLabel = next;
    notifyListeners();
  }

  void _onScanResults(List<DiscoveredDevice> results) {
    _scanResults = results;
    // FB-113 (B). Compared with [_ownsStallRun] rather than against
    // `_setupFailuresDeviceId` directly: after an iOS rebind the same unit is
    // advertising under the id the run was REQUESTED for, not the one it was
    // counted under — the asymmetry FB-87 ① cost us once already.
    if (_stalledRun && results.any((r) => _ownsStallRun(r.id))) {
      _armStallRetry('scan');
    }
    notifyListeners();
  }

  /// Record a capture state mark — the user declaring into the log what they
  /// just did to the hardware ("Type-C plugged in", "charging now").
  ///
  /// The log records what the device said; without this it records nothing
  /// about what was happening to it, and several byte→meaning questions have no
  /// second channel to check against, so they cannot be settled by more passive
  /// captures however many arrive. The code is a fixed ASCII token precisely so
  /// a hundred different reporters produce something a tool can compare.
  ///
  /// Writes through the always-on event path, the same one `link: ready` uses,
  /// so a mark cannot be lost to `rawPacketLog` being off. The UI only offers
  /// marking while raw logging is on — a mark with no packets beside it has
  /// nothing to correlate against — but if one is somehow requested anyway,
  /// silently discarding it would be the worst outcome: the user would believe
  /// their ground truth was recorded when it was not, and mislabelled ground
  /// truth is worse than none.
  void markCaptureState(CaptureMark mark, String label, {String? note}) {
    _event(mark.logLine(label, note: note));
  }

  /// Close a marked interval, so the analysis side gets a span rather than a
  /// start — without an end mark the next mark is the only bound, and a
  /// capture that simply stops leaves the last state running forever.
  void markCaptureEnd(CaptureMark mark) => _event(mark.endLogLine());

  /// Record that a guided step was deliberately passed over. Distinct from an
  /// absent mark: only one of the two is a reason to ask for a re-capture.
  void markCaptureSkipped(CaptureMark mark) =>
      _event(CaptureMark.skippedLogLine(mark));

  /// Cap on scan-roster lines per scan. A crowded site is real — one field
  /// capture saw 31 peripherals in a single pass — but the log budget is
  /// shared with telemetry, so the roster is bounded rather than unbounded.
  static const int kScanRosterLogLimit = 40;

  void _onScanning(bool scanning) {
    if (_scanning == scanning) return;
    _scanning = scanning;
    if (!scanning) {
      _presenceScan = false;
      _event('scan done: ${_scanResults.length} device(s)');
      // The roster is written BEFORE any UI filtering, which is the whole
      // point — it has to contain the entries the list hides. Without
      // it, "I cannot find my device" is unanswerable: we cannot tell a
      // radio-level miss from a filter-level hide, and those need opposite
      // fixes. Logged in the controller, not BleService, because `_scanResults`
      // is already the de-duplicated final list here.
      // The roster is the ONE place that logs units the user does not own —
      // every nearby advertiser lands here, so on Android it would publish
      // bystanders' MACs into a file the user mails out. The hash keeps what
      // the roster is for: "same unit → same fragment" still correlates a scan
      // hit with the `connect →` line that follows it, and the diagnostic value
      // for FB-24 sits in name/rssi/vendor, not in the id.
      for (final r in _scanResults.take(kScanRosterLogLimit)) {
        _event("scan hit id=${shortDeviceHash(r.id)} name='${r.name}' "
            'rssi=${r.rssi} vendor=${r.isVendor}');
      }
      if (_scanResults.length > kScanRosterLogLimit) {
        _event('scan roster truncated at $kScanRosterLogLimit of '
            '${_scanResults.length} — say so rather than let the file imply '
            'the scan found only that many');
      }
    }
    notifyListeners();
  }

  void _onAdapterState(BluetoothAdapterState s) {
    final prev = _adapter;
    if (prev == s) return;
    _adapter = s;
    // D.2: when the radio / permission resolves to ON after having been
    // not-yet-on (iOS `.unknown`/`.unauthorized`/`.notDetermined` → `.on`, or
    // the user toggled the radio), automatically re-fire a scan the user had
    // asked for so they don't have to tap rescan again.
    //
    // `!_detailVisible` closes the one hole the W-3 rewiring leaves: the user
    // can turn the radio on while a device page is up, and re-firing then would
    // start a scan behind a page that is supposed to have stopped it. The
    // intent is not lost — `_wantScan` still holds it, and [setDetailVisible]
    // starts the scan when the page closes.
    if (s == BluetoothAdapterState.on &&
        prev != BluetoothAdapterState.on &&
        _wantScan &&
        !_scanning &&
        !_detailVisible) {
      unawaited(startScan());
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _settings.removeListener(_onSettingsChanged);
    unawaited(WakelockPlus.toggle(enable: false).catchError((_) {}));
    // Never leave an ongoing notification behind claiming we are monitoring.
    if (_monitorRunning) {
      _monitorRunning = false;
      unawaited(_monitor.stop());
    }
    _reconnectTimer?.cancel();
    // design 0060: only the TIMER. `_restoredArm` is deliberately left set, so
    // the `_cancelAutoConnectWatchdog` below still sees a reason to delete the
    // row — a teardown inside the reconciliation window is an ordinary close
    // like any other (ruling (c)), and carrying the arm into a third launch
    // would report an episode two processes old.
    _coldReconcileTimer?.cancel();
    _coldReconcileTimer = null;
    _cancelAutoConnectWatchdog();
    _resumeProbeTimer?.cancel();
    // Safe after the notifier itself is disposed — AppServices tears telemetry
    // down first, and ChangeNotifier.removeListener documents that it "is
    // allowed to be called on disposed instances for usability reasons".
    _health?.removeListener(_onHealthChanged);
    unawaited(_linkSub?.cancel());
    unawaited(_diagnosticsSub?.cancel());
    unawaited(_scanSub?.cancel());
    unawaited(_scanningSub?.cancel());
    unawaited(_adapterSub?.cancel());
    unawaited(_telemetrySub?.cancel());
    unawaited(_monitorStopSub?.cancel());
    _monitor.dispose();
    _modeWritesInFlight.clear();
    super.dispose();
  }
}

/// Stamp a frozen reading with the clock time it was actually taken.
///
/// Pure + unit-testable, and language-free for the same reason
/// [formatMonitorBody] is: `HH:mm` needs no translation.
///
/// An ABSOLUTE time, not "3 minutes ago". A relative age is wrong the moment
/// it is posted and only stays right if the notification is re-posted on a
/// timer — a battery cost, for a line nobody is watching second by second. A
/// clock time is posted once and remains true.
///
/// [at] null (nothing has ever arrived) leaves the body alone: there is no
/// moment to name, and inventing one is exactly the confusion
/// [TelemetryHealth.lastTelemetryAt] warns about.
String formatStaleMonitorBody(String body, DateTime? at) {
  if (at == null) return body;
  final hh = at.hour.toString().padLeft(2, '0');
  final mm = at.minute.toString().padLeft(2, '0');
  final stamp = '($hh:$mm)';
  return body.isEmpty ? stamp : '$body $stamp';
}

/// Reading line for the ongoing monitor notification. Pure + unit-testable.
///
/// Units only (V / % / °C), no translated words, so it needs no l10n and stays
/// correct in any language. Absent fields are dropped rather than shown as a
/// placeholder — a capacitor sends no SOC, and "—%" reads as a fault.
///
/// Two decimals on the voltage, same ruling as the readouts grid (FB-81,
/// 2026-08-17). This line is the easiest of the four sites to forget, and it is
/// the worst one to leave behind: the notification sits beside the app rather
/// than inside it, so a mismatch here shows both numbers at once.
String formatMonitorBody(TelemetrySample s) {
  final parts = <String>[
    if (s.pvlt != null) '${s.pvlt!.toStringAsFixed(2)} V',
    if (s.socPercent != null) '${s.socPercent}%',
    if (s.temperatureC != null) '${s.temperatureC}°C',
  ];
  return parts.join(' · ');
}

/// Exponential auto-reconnect backoff (D.4). Pure + unit-testable.
///
/// Returns `base * 2^attempt`, clamped to [cap]. `attempt` is the zero-based
/// retry index (0 → base, 1 → 2×base, …). Negative inputs are treated as 0.
Duration reconnectBackoff(
  int attempt, {
  Duration base = const Duration(seconds: 2),
  Duration cap = const Duration(seconds: 30),
}) {
  final n = attempt < 0 ? 0 : (attempt > 16 ? 16 : attempt);
  final ms = base.inMilliseconds * (1 << n);
  final capMs = cap.inMilliseconds;
  return Duration(milliseconds: ms > capMs ? capMs : ms);
}
