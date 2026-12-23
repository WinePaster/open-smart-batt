// design 0114 — a settings row keeps one line on screen; the longer
// explanation sits behind an ⓘ and opens in a bottom sheet.
//
// What is pinned:
//   1. no `info` ⇒ no ⓘ, and tapping the text opens nothing (rows unchanged);
//   2. `info` ⇒ ⓘ next to the label; tapping the ⓘ, the label or the caption
//      opens a sheet titled with the label and showing the text;
//   3. opening it never flips the row's switch;
//   4. in Settings: the rows 0114 §3 lists carry an ⓘ, and 「多裝置連接管理」
//      sits in the 連線 card directly under 自動連線 (Q5).

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/settings/settings_screen.dart';
import 'package:open_smart_batt/ui/widgets/industrial.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeBle extends BleService {
  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  bool get isScanning => false;
}

final _info = find.byKey(const ValueKey('settings-row-info'));

Widget _app(Widget child) => MaterialApp(
      theme: AppTheme.light(),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(body: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  group('SettingsRow', () {
    Future<List<bool>> pumpRow(WidgetTester tester, {String? info}) async {
      final flips = <bool>[];
      await tester.pumpWidget(_app(SettingsRow(
        label: 'Label',
        sub: 'One line.',
        info: info,
        trailing: Switch(value: false, onChanged: flips.add),
      )));
      return flips;
    }

    testWidgets('no info: no ⓘ, and the text opens nothing', (tester) async {
      await pumpRow(tester);
      expect(_info, findsNothing);
      await tester.tap(find.text('One line.'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    });

    for (final (what, target) in [
      ('the ⓘ', _info),
      ('the caption', find.text('One line.')),
    ]) {
      testWidgets('info: tapping $what opens the sheet, switch untouched',
          (tester) async {
        final flips = await pumpRow(tester, info: 'The longer story.');
        expect(_info, findsOneWidget);
        expect(find.text('The longer story.'), findsNothing);
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        final sheet = find.byType(BottomSheet);
        expect(find.descendant(of: sheet, matching: find.text('Label')),
            findsOneWidget);
        expect(
            find.descendant(
                of: sheet, matching: find.text('The longer story.')),
            findsOneWidget);
        expect(flips, isEmpty, reason: 'opening the ⓘ must not flip it');
      });
    }

    testWidgets('the tap area is far larger than the 16 dp icon',
        (tester) async {
      await pumpRow(tester, info: 'x');
      final area = tester.getSize(find.ancestor(
          of: find.text('One line.'), matching: find.byType(InkWell)).first);
      expect(area.height, greaterThanOrEqualTo(30));
      expect(area.width, greaterThanOrEqualTo(40));
    });
  });

  group('Settings screen', () {
    late AppServices s;

    Future<void> boot(WidgetTester tester) async {
      await tester.runAsync(() async {
        final db = await AppDatabase.open(
            path: inMemoryDatabasePath, factory: databaseFactoryFfi);
        s = await AppServices.create(appDatabase: db, ble: _FakeBle());
      });
      tester.view.physicalSize = const Size(900, 8000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<AppServices>.value(value: s),
          Provider<BleService>.value(value: s.ble),
          Provider<LogRepo>.value(value: s.logRepo),
          ChangeNotifierProvider<SettingsController>.value(value: s.settings),
          ChangeNotifierProvider<DeviceController>.value(value: s.devices),
          ChangeNotifierProvider<ConnectionController>.value(
              value: s.connection),
          ChangeNotifierProvider<TelemetryController>.value(
              value: s.telemetry),
          ChangeNotifierProvider<AlertController>.value(value: s.alerts),
          ChangeNotifierProvider<GForceController>.value(value: s.gforce),
        ],
        child: _app(const SettingsScreen()),
      ));
      await tester.pump();
    }

    Future<void> teardown(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => s.appDb.db.rawQuery('SELECT 1'));
      await tester.runAsync(s.dispose);
    }

    testWidgets('the 0114 rows carry an ⓘ that opens their own text',
        (tester) async {
      await boot(tester);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      // Rows on every platform (background monitor is platform-split and
      // pinned by its own copy test).
      for (final (label, info) in [
        (l10n.settingsAutoReconnectLabel, l10n.settingsAutoReconnectInfo),
        (l10n.multiLinkSettingLabel, l10n.multiLinkSettingInfo),
        (l10n.settingsScanRssiLabel, l10n.settingsScanRssiInfo),
        (l10n.settingsAllowLandscapeLabel, l10n.settingsAllowLandscapeInfo),
        (l10n.settingsRetentionLabel, l10n.settingsRetentionInfo),
        (l10n.settingsRawPacketLogLabel, l10n.settingsRawPacketLogInfo),
        // review Q11: the row under the raw-log row has one too.
        (l10n.settingsShowMarkBarLabel, l10n.settingsShowMarkBarInfo),
      ]) {
        final row = find.ancestor(
            of: find.textContaining(label, findRichText: true),
            matching: find.byType(SettingsRow));
        expect(row, findsOneWidget, reason: label);
        final icon = find.descendant(of: row, matching: _info);
        expect(icon, findsOneWidget, reason: label);
        await tester.ensureVisible(icon);
        await tester.tap(icon);
        await tester.pumpAndSettle();
        expect(find.text(info), findsOneWidget, reason: label);
        Navigator.of(tester.element(find.byType(BottomSheet))).pop();
        await tester.pumpAndSettle();
      }
      await teardown(tester);
    });

    testWidgets('多裝置連接管理 sits directly under 自動連線 (0114 Q5)',
        (tester) async {
      await boot(tester);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      final rows = tester
          .widgetList<SettingsRow>(find.byType(SettingsRow))
          .map((r) => r.label)
          .toList();
      final auto = rows.indexOf(l10n.settingsAutoReconnectLabel);
      expect(auto, greaterThanOrEqualTo(0));
      expect(rows[auto + 1], l10n.multiLinkSettingLabel);
      await teardown(tester);
    });
  });
}
