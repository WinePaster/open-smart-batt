// Owner ruling 2026-12-24 (review Q4): side-loaded Android builds point to
// Google Play, and no update text tells anybody to uninstall.
//
//   U1  (SET-01) `updateAvailableBody` never says to uninstall — doing so
//       wipes history, saved devices and settings, and has been unnecessary
//       since v0.6.10 (one release key for every build);
//   U2  `AppConfig.open` (the GitHub APK channel) names the Play listing;
//       the Play build and any hand-built config do not;
//   U3  on launch, Android + a Play listing ⇒ the "moved to Google Play"
//       notice, its button opens the listing, and GitHub is NOT asked;
//   U4  once per installed version (an `AckMarker`, no schema migration);
//   U5  iOS ⇒ nothing at all;
//   U6  a config with only `updateRepo` still runs the GitHub check — the
//       control that proves U3's "no request" can see a request;
//   U7  Settings → 關於: the 「檢查更新」 row is replaced by the Play row.
//
// The launcher is the url_launcher method channel, mocked; GitHub is
// `package:http`'s zone client, counted. Database waits in U7 use the barrier
// in support/db_settle.dart.
//
// CLEAN-ROOM: expectations derive from this project's own source.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' show MockClient;
import 'package:package_info_plus/package_info_plus.dart';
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
import 'package:open_smart_batt/ui/util/update_check.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _playUrl =
    'https://play.google.com/store/apps/details?id=com.winepaster.openSmartBatt';

/// The GitHub path's config shape with no Play listing — what U6 needs.
const AppConfig _githubOnly = AppConfig(
  appName: 'OpenSmartBatt',
  edition: AppEdition.community,
  projectUrl: 'https://github.com/WinePaster/open-smart-batt',
  updateRepo: 'WinePaster/open-smart-batt',
);

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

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

  late Directory markers;
  late AppLocalizations l10n;
  final launched = <String>[];
  var githubRequests = 0;
  final github = MockClient((req) async {
    githubRequests++;
    return http.Response('{}', 404);
  });

  void setVersion(String v) => PackageInfo.setMockInitialValues(
        appName: 'OpenSmartBatt',
        packageName: 'com.winepaster.openSmartBatt',
        version: v,
        buildNumber: '1',
        buildSignature: '',
      );

  setUp(() async {
    markers = await Directory.systemTemp.createTemp('osb-update-notice');
    AckMarker.debugDirectoryOverride = markers;
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    launched.clear();
    githubRequests = 0;
    setVersion('0.7.52');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_launcher, (call) async {
      if (call.method == 'launch') {
        launched.add((call.arguments as Map)['url'] as String);
        return true;
      }
      return call.method == 'canLaunch';
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_launcher, null);
    AckMarker.debugDirectoryOverride = null;
    debugLaunchUpdateIsAndroid = null;
    if (markers.existsSync()) await markers.delete(recursive: true);
  });

  group('U1 — SET-01: the update text never says to uninstall', () {
    test('zh and en', () async {
      final zh = await AppLocalizations.delegate.load(const Locale('zh'));
      final zhBody = zh.updateAvailableBody('0.7.52');
      final enBody = l10n.updateAvailableBody('0.7.52');
      expect(zhBody, isNot(contains('解除安裝')));
      expect(enBody.toLowerCase(), isNot(contains('uninstall')));
      // And it says the records survive, which is the point of the change.
      expect(zhBody, contains('歷史紀錄與設定都會保留'));
      expect(enBody, contains('history and settings are kept'));
    });
  });

  group('U2 — which configs carry the Play listing', () {
    test('the GitHub APK channel does, the Play build does not', () {
      expect(AppConfig.open.movedToPlayStoreUrl, _playUrl);
      expect(kPlayStoreListingUrl, _playUrl);
      expect(AppConfig.openPlay.movedToPlayStoreUrl, isNull);
      expect(AppConfig.forChannel('play').movedToPlayStoreUrl, isNull);
      expect(_githubOnly.movedToPlayStoreUrl, isNull,
          reason: 'optional, default null: other editions compile unchanged');
    });
  });

  /// Pump a bare app under [config] and run the launch step once.
  Future<void> launch(WidgetTester tester, AppConfig config) async {
    late BuildContext ctx;
    await tester.pumpWidget(AppConfigScope(
      config: config,
      child: MaterialApp(
        theme: AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.expand();
        })),
      ),
    ));
    http.runWithClient(() => unawaited(runLaunchUpdateCheck(ctx)), () => github);
    await tester.pumpAndSettle();
  }

  group('U3/U4/U5/U6 — the launch step', () {
    testWidgets('U3 Android + Play listing: notice, button opens Play, '
        'no GitHub request', (tester) async {
      debugLaunchUpdateIsAndroid = true;
      await launch(tester, AppConfig.open);
      expect(find.text(l10n.storeMovedTitle), findsOneWidget);
      expect(find.text(l10n.storeMovedBody), findsOneWidget);
      expect(find.text(l10n.updateLaterButton), findsOneWidget);

      await tester.tap(find.text(l10n.storeMovedOpenButton));
      // The marker write is real file IO, so give real time a turn.
      await pumpUntil(tester, () => launched.isNotEmpty,
          waitingFor: 'the Play listing to be opened');
      await tester.pumpAndSettle();
      expect(find.text(l10n.storeMovedTitle), findsNothing);
      expect(launched, [_playUrl]);
      expect(githubRequests, 0,
          reason: 'GitHub Releases stopped at v0.7.50; it must not be asked');
    });

    testWidgets('U4 once per installed version; 「稍後」 counts as seen',
        (tester) async {
      debugLaunchUpdateIsAndroid = true;
      await launch(tester, AppConfig.open);
      await tester.tap(find.text(l10n.updateLaterButton));
      await pumpUntil(tester, () => markers.listSync().isNotEmpty,
          waitingFor: 'the seen-marker file');
      await tester.pumpAndSettle();
      expect(launched, isEmpty, reason: 'later opens nothing');
      expect(await playStoreMovedMarker('0.7.52').acknowledged(), isTrue);

      // Next cold start, same version: nothing.
      await launch(tester, AppConfig.open);
      expect(find.text(l10n.storeMovedTitle), findsNothing);

      // Another side-loaded version: told once more.
      setVersion('0.7.53');
      await launch(tester, AppConfig.open);
      expect(find.text(l10n.storeMovedTitle), findsOneWidget);
      expect(githubRequests, 0);
    });

    testWidgets('U5 iOS: nothing at all', (tester) async {
      debugLaunchUpdateIsAndroid = false;
      await launch(tester, AppConfig.open);
      expect(find.byType(AlertDialog), findsNothing);
      expect(githubRequests, 0);
      expect(await playStoreMovedMarker('0.7.52').acknowledged(), isFalse);
    });

    testWidgets('U6 control: updateRepo without a Play listing asks GitHub',
        (tester) async {
      debugLaunchUpdateIsAndroid = true;
      await launch(tester, _githubOnly);
      expect(githubRequests, 1,
          reason: 'proves the counter sees the GitHub path when it runs');
      expect(find.text(l10n.storeMovedTitle), findsNothing);
    });

    testWidgets('the manual check is inert under a Play listing', (tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.expand();
        })),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ));
      // No scope ⇒ AppConfig.open, which carries the listing.
      http.runWithClient(
          () => unawaited(runUpdateCheck(ctx, manual: true)), () => github);
      await tester.pumpAndSettle();
      expect(githubRequests, 0);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('U7 — Settings → 關於', () {
    setUpAll(sqfliteFfiInit);

    late AppServices services;

    Future<void> pumpSettings(WidgetTester tester, AppConfig config) async {
      await tester.runAsync(() async {
        final db = await AppDatabase.open(
          path: inMemoryDatabasePath,
          factory: databaseFactoryFfi,
        );
        services =
            await AppServices.create(appDatabase: db, ble: _FakeBleService());
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await services.dispose();
      });
      tester.view.physicalSize = const Size(900, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(AppConfigScope(
        config: config,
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
            home: const Scaffold(body: SettingsScreen()),
          ),
        ),
      ));
      await settleDb(tester, services);
    }

    const playRow = ValueKey('settings-play-update');
    const checkRow = ValueKey('settings-check-update');

    // The rows are Android-only by `!Platform.isIOS`; the test host is not
    // iOS, so they are drawn here as on an Android phone.
    testWidgets('Play listing ⇒ the Play row replaces 「檢查更新」, and opens it',
        (tester) async {
      await pumpSettings(tester, AppConfig.open);
      await tester.scrollUntilVisible(find.byKey(playRow), 300);
      expect(find.text(l10n.settingsStoreUpdateLabel), findsOneWidget);
      expect(find.text(l10n.settingsStoreUpdateSub), findsOneWidget);
      expect(find.byKey(checkRow), findsNothing);
      expect(find.text(l10n.settingsCheckUpdateLabel), findsNothing);

      await http.runWithClient(() async {
        await tester.tap(find.byKey(playRow));
        await settleDb(tester, services);
      }, () => github);
      expect(launched, [_playUrl]);
      expect(githubRequests, 0);
    });

    testWidgets('updateRepo only ⇒ 「檢查更新」 as before', (tester) async {
      await pumpSettings(tester, _githubOnly);
      await tester.scrollUntilVisible(find.byKey(checkRow), 300);
      expect(find.byKey(playRow), findsNothing);
    });

    testWidgets('the Play build ⇒ neither row', (tester) async {
      await pumpSettings(tester, AppConfig.openPlay);
      await tester.scrollUntilVisible(
          find.text(l10n.settingsGithubLabel), 300);
      expect(find.byKey(playRow), findsNothing);
      expect(find.byKey(checkRow), findsNothing);
    });
  });
}
