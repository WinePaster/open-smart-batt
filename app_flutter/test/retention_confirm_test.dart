// Owner ruling 2026-12-24 (review Q9) — Settings → 資料 → 歷史保留期限 asks
// before SHORTENING deletes anything.
//
// Before: one tap on the segmented control applied the new period and pruned
// on the spot, while 「清除歷史」 beside it asked first. What has to hold now:
//
//   C1  shorten with rows old enough to go ⇒ a danger confirmation that names
//       the cutoff and the exact row count;
//   C2  cancel ⇒ the setting, the control and the rows are all untouched;
//   C3  confirm ⇒ exactly the counted rows go, and the setting is applied;
//   C4  shorten with nothing that old ⇒ no dialog, applied as before;
//   C5  lengthen ⇒ no dialog, applied as before.
//
// Driven through the real screen with the real database (same host as
// `report_problem_test.dart`). Database waits use the barrier in
// support/db_settle.dart, not a clock.
//
// CLEAN-ROOM: expectations derive from this project's own source.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import 'support/db_settle.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/config/app_config.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/settings/settings_screen.dart';
import 'package:open_smart_batt/ui/widgets/industrial.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// No update channel, so the About card has no network row to worry about.
const AppConfig _config = AppConfig(
  appName: 'OpenSmartBatt',
  edition: AppEdition.community,
  projectUrl: 'https://example.invalid/osb',
  updateRepo: null,
);

/// Inert BleService — nothing here touches the link.
class _FakeBleService extends BleService {
  final _telemetryOut = StreamController<TelemetrySample>.broadcast();

  @override
  Stream<TelemetrySample> get telemetry => _telemetryOut.stream;

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();

  @override
  Stream<bool> get scanning => const Stream<bool>.empty();

  @override
  bool get isScanning => false;

  @override
  Future<void> dispose() async {
    await _telemetryOut.close();
    await super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late AppServices services;
  late AppLocalizations l10n;
  // The plain copy test at the end boots nothing.
  var booted = false;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  tearDown(() async {
    if (booted) await services.dispose();
    booted = false;
  });

  /// [ages] are how old each history row is. The retention is stored AFTER the
  /// rows, through the repo, so the launch prune cannot have touched them.
  Future<void> boot(WidgetTester tester,
      {required RetentionPolicy retention,
      required List<Duration> ages}) async {
    await tester.runAsync(() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      services =
          await AppServices.create(appDatabase: db, ble: _FakeBleService());
      booted = true;
      await servicesBarrier(services);
      final now = DateTime.now();
      for (final age in ages) {
        await services.historyRepo.insertSample(
            TelemetrySample(timestamp: now.subtract(age), pvlt: 12.8));
      }
      await services.settingsRepo.saveSettings(
          services.settings.settings.copyWith(retention: retention));
      await services.settings.load();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
    });
  }

  Future<void> settle(WidgetTester tester, {int rounds = 20}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.runAsync(() => servicesBarrier(services));
    }
    await tester.pump();
  }

  Widget host(Widget home) => AppConfigScope(
        config: _config,
        child: MultiProvider(
          providers: [
            Provider<AppServices>.value(value: services),
            Provider<BleService>.value(value: services.ble),
            Provider<HistoryRepo>.value(value: services.historyRepo),
            Provider<DeviceRepo>.value(value: services.deviceRepo),
            Provider<SettingsRepo>.value(value: services.settingsRepo),
            Provider<LogRepo>.value(value: services.logRepo),
            ChangeNotifierProvider<SettingsController>.value(
                value: services.settings),
            ChangeNotifierProvider<DeviceController>.value(
                value: services.devices),
            ChangeNotifierProvider<ConnectionController>.value(
                value: services.connection),
            ChangeNotifierProvider<TelemetryController>.value(
                value: services.telemetry),
            ChangeNotifierProvider<AlertController>.value(
                value: services.alerts),
            ChangeNotifierProvider<GForceController>.value(
                value: services.gforce),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: home,
          ),
        ),
      );

  Finder retentionControl() => find.byType(SegmentedControl<RetentionPolicy>);

  /// Tap the [label] segment of the retention control.
  Future<void> pick(WidgetTester tester, String label) async {
    tester.view.physicalSize = const Size(900, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host(const Scaffold(body: SettingsScreen())));
    await settle(tester, rounds: 10);
    await tester.scrollUntilVisible(retentionControl(), 200);
    await tester.tap(find.descendant(
        of: retentionControl(), matching: find.text(label)));
    await settle(tester);
  }

  RetentionPolicy shown(WidgetTester tester) => tester
      .widget<SegmentedControl<RetentionPolicy>>(retentionControl())
      .selected;

  Future<int> rows(WidgetTester tester) async {
    late int n;
    await tester.runAsync(() async => n = await services.historyRepo.count());
    return n;
  }

  const old = [Duration(days: 40), Duration(days: 60)];
  const recent = [Duration(days: 5)];

  testWidgets('C1/C2 — shorten with old rows asks; cancel changes nothing',
      (tester) async {
    await boot(tester,
        retention: RetentionPolicy.forever, ages: [...old, ...recent]);
    await pick(tester, l10n.retention30Days);

    expect(find.text(l10n.settingsRetentionShrinkTitle), findsOneWidget);
    // The body names the period, the exact count and the cutoff.
    final body = find.textContaining('2 records from before');
    expect(body, findsOneWidget);
    final text = tester.widget<Text>(body).data!;
    expect(text, contains('"${l10n.retention30Days}"'));
    final stamp =
        RegExp(r'\d{4}/\d{2}/\d{2} \d{2}:\d{2}').firstMatch(text)!.group(0)!;
    final cutoff = DateFormat('yyyy/MM/dd HH:mm').parse(stamp);
    final expected = DateTime.now().subtract(const Duration(days: 30));
    expect(cutoff.difference(expected).inMinutes.abs(), lessThanOrEqualTo(2),
        reason: 'the cutoff shown is now − 30 days');

    await tester.tap(find.text(l10n.commonCancel));
    await settle(tester);
    expect(find.text(l10n.settingsRetentionShrinkTitle), findsNothing);
    expect(services.settings.retention, RetentionPolicy.forever);
    expect(shown(tester), RetentionPolicy.forever,
        reason: 'the control stays on the old segment');
    expect(await rows(tester), 3, reason: 'cancel deletes nothing');
  });

  testWidgets('C3 — confirm deletes exactly the counted rows', (tester) async {
    await boot(tester,
        retention: RetentionPolicy.forever, ages: [...old, ...recent]);
    await pick(tester, l10n.retention30Days);
    expect(find.textContaining('2 records from before'), findsOneWidget);

    await tester.tap(find.text(l10n.settingsRetentionShrinkConfirm));
    await settle(tester);
    expect(services.settings.retention, RetentionPolicy.days30);
    expect(shown(tester), RetentionPolicy.days30);
    expect(await rows(tester), 1, reason: 'the two counted rows went');
  });

  testWidgets('C4 — shorten with nothing that old: no dialog, applied',
      (tester) async {
    await boot(tester, retention: RetentionPolicy.forever, ages: recent);
    await pick(tester, l10n.retention30Days);
    expect(find.text(l10n.settingsRetentionShrinkTitle), findsNothing);
    expect(services.settings.retention, RetentionPolicy.days30);
    expect(await rows(tester), 1);
  });

  testWidgets('C5 — lengthen: no dialog, applied', (tester) async {
    await boot(tester, retention: RetentionPolicy.days30, ages: recent);
    await pick(tester, l10n.retention365Days);
    expect(find.text(l10n.settingsRetentionShrinkTitle), findsNothing);
    expect(services.settings.retention, RetentionPolicy.days365);
    expect(await rows(tester), 1);
  });

  test('zh copy reads as written, with a grouped count', () async {
    final zh = await AppLocalizations.delegate.load(const Locale('zh'));
    final s = zh.settingsRetentionShrinkBody('30 天', 1234, '2026/11/24 14:05');
    expect(s, '改成「30 天」會立刻刪除 2026/11/24 14:05 以前的 1,234 筆紀錄。此動作無法復原。');
  });
}
