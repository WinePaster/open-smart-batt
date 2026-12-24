/// OpenSmartBatt — Settings screen (mockup screen 5).
///
/// Five cards: 連線 (connection), 顯示 (display), 資料 (data), 診斷/開發者
/// (diagnostics — raw BLE packet log DEFAULT OFF + export `.log`), and 關於
/// (about: version / GitHub / PROTOCOL.md / copyright). All settings bind to
/// [SettingsController]; data/log actions go through [TelemetryController].
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../alerts/alert_consent_dialog.dart';
import '../dashboard/capture_mark_labels.dart';
import '../diagnostics/capture_wizard.dart';
import '../../config/app_config.dart';
import '../../demo/demo.dart';
import '../../models/models.dart';
import '../../state/state.dart';
import '../../theme/app_theme.dart';
import '../util/export_scope.dart';
import '../util/export_share.dart';
import '../util/export_writers.dart';
import '../util/update_check.dart';
import '../vehicles/vehicle_ui.dart';
import '../vehicles/vehicles_page.dart';
import '../widgets/industrial.dart';
import '../../ble/ble.dart' show BleService;
import 'conn_priority.dart';
import 'g_calibration_wizard.dart';
import 'measurement_explainer.dart';
import 'partners_page.dart';
import 'report_problem.dart';
import 'g_meter_consent_dialog.dart';
import 'speed_consent_dialog.dart';
import 'thanks_list.dart';

part 'settings_connection_card.dart';
part 'settings_display_card.dart';
part 'settings_alerts_card.dart';
part 'settings_data_card.dart';
part 'settings_diagnostics_card.dart';
part 'settings_about_card.dart';
part 'settings_widgets.dart';


/// Community project links (mockup startup disclaimer + About card).
const String kGithubUrl = 'https://github.com/WinePaster/open-smart-batt';
const String kProtocolUrl =
    'https://github.com/WinePaster/open-smart-batt/blob/main/docs/PROTOCOL.md';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, this.deviceInfoPanelBuilder});

  // 🔴 `onOpenDevices` is GONE (design 0051). It existed for exactly one row —
  // the design 0046 R20 signpost to the watchface picker — and that row went
  // with the picker. A callback threaded from the shell to nothing is how a
  // screen quietly grows a second navigation path later, so it is removed
  // rather than left available.

  /// Optional device-info panel supplied by a closed-source build. NULL on the
  /// open build, where nothing is rendered and the screen is byte-identical to
  /// before the slot existed.
  ///
  /// The open side knows only WHERE the panel goes, never what it contains: a
  /// closed composition root passes `bootstrap(deviceInfoPanelBuilder: …)` and
  /// reads its own [DeviceMetadata] inside the builder. No closed selector,
  /// label or field name is referenced here.
  final WidgetBuilder? deviceInfoPanelBuilder;

  @override
  Widget build(BuildContext context) {
    final panel = deviceInfoPanelBuilder;
    return ListView(
      padding: const EdgeInsets.fromLTRB(15, 3, 15, 14),
      children: [
        const _ConnectionCard(),
        if (panel != null) panel(context),
        const _DisplayCard(),
        const _AlertsCard(),
        const _DataCard(),
        const _DiagnosticsCard(),
        const _AboutCard(),
      ],
    );
  }
}
