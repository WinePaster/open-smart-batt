// The history export and "export all data" describe one phone the same way.
//
// Both files are the same CSV, and until design 0118 S3 each had its own copy
// of the code that reads the phone-side facts — build, mode, theme, switches,
// the multi-link lines, whose unit is on the link. The two copies had not
// drifted yet; design 0070 and FB-109 are the two times something like this did,
// and both shipped, because nothing compared the files.
//
// So this compares the files. With the same unit and no range the two exports
// must be the same bytes, except for the line that says when they were written.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/config/app_config.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/ui/util/export_scope.dart';
import 'package:open_smart_batt/ui/util/export_writers.dart';
import 'package:open_smart_batt/ui/util/history_csv_export.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _saved = 'AA:BB:CC:DD:EE:01';
const _unsaved = 'AA:BB:CC:DD:EE:02';

const _config = AppConfig(
  appName: 'BrandUnderTest',
  edition: AppEdition.pro,
  projectUrl: 'https://example.invalid/pro',
  updateRepo: null,
);

class _QuietBle extends BleService {
  @override
  Stream<TelemetrySample> get telemetry => const Stream.empty();
  @override
  Stream<BluetoothAdapterState> get adapterState => const Stream.empty();
  @override
  Stream<bool> get scanning => const Stream.empty();
  @override
  bool get isScanning => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const share = MethodChannel('dev.fluttercommunity.plus/share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tmp;
  late AppServices services;
  final shared = <String>[];

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('osb-same-facts');
    shared.clear();
    messenger.setMockMethodCallHandler(paths, (_) async => tmp.path);
    messenger.setMockMethodCallHandler(share, (call) async {
      final args = call.arguments;
      if (args is Map) shared.addAll(((args['paths'] as List?) ?? []).cast());
      return 'com.example.test';
    });
    final db = await AppDatabase.open(
        path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    services = await AppServices.create(
        appDatabase: db, ble: _QuietBle(), multiLinkBuild: true);
  });

  tearDown(() async {
    await services.dispose();
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(share, null);
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<BuildContext> pumpHost(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(AppConfigScope(
      config: _config,
      child: MultiProvider(
        providers: [
          Provider<AppServices>.value(value: services),
          ChangeNotifierProvider<SettingsController>.value(
              value: services.settings),
          ChangeNotifierProvider<DeviceController>.value(
              value: services.devices),
          ChangeNotifierProvider<ConnectionController>.value(
              value: services.connection),
          ChangeNotifierProvider<TelemetryController>.value(
              value: services.telemetry),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(builder: (c) {
              context = c;
              return const SizedBox();
            }),
          ),
        ),
      ),
    ));
    return context;
  }

  /// Both exports of [target], as lines, with the time stamp taken out.
  Future<({List<String> history, List<String> all})> both(
    WidgetTester tester,
    BuildContext context,
    ExportTarget target,
  ) async {
    late List<String> history, all;
    await tester.runAsync(() async {
      final capture = ExportCapture.of(context, target);
      final file = File('${tmp.path}/all.csv');
      final writing = writeAllDataCsv(capture, file);
      final exporting = exportHistoryCsv(context,
          target: target, since: null, until: null, window: 'all');
      expect(await writing, greaterThan(0));
      await exporting;
      expect(shared, hasLength(1), reason: 'the history export shared nothing');
      history = await File(shared.single).readAsLines();
      all = await file.readAsLines();
    });
    List<String> strip(List<String> l) =>
        [for (final s in l) if (!s.startsWith('# exported')) s];
    expect(history.length - strip(history).length, 1,
        reason: 'the time stamp line was not found, so nothing was compared');
    return (history: strip(history), all: strip(all));
  }

  Future<void> seed(WidgetTester tester, AppMode mode) => tester.runAsync(() async {
        await services.devices.saveNew(_saved, 'Cap #1', name: 'RCE-SCAP_II');
        final at = DateTime.now().subtract(const Duration(minutes: 5));
        for (final id in [_saved, _unsaved]) {
          await services.historyRepo.insertSample(
            TelemetrySample(
                timestamp: at, pvlt: 13.1, svlt: 13.1, temperatureC: 25),
            deviceId: id,
          );
        }
        // Every one of these is a line in the preamble, and none is at its
        // default: a fact read from the wrong place has to show.
        final s = services.settings;
        await s.setThemeMode(AppThemeMode.light);
        await s.setAccentTheme('azure');
        await s.setSpeedDetection(true);
        await s.setGMeterEnabled(true);
        await services.multiLink!.setEnabled(true);
        await s.setMode(mode);
      });

  for (final mode in AppMode.values) {
    testWidgets('${mode.name} mode: the two files are the same but for the time',
        (tester) async {
      await seed(tester, mode);
      final context = await pumpHost(tester);
      final out = await both(tester, context, ExportTarget.all);
      expect(out.history, out.all);

      // The comparison is only worth something if the facts are in there.
      final head = out.history.where((l) => l.startsWith('#')).join('\n');
      expect(head, contains('BrandUnderTest history export'));
      expect(head, contains('mode: ${mode.name}'));
      expect(head, contains('azure'));
      expect(head.contains('multilink:'), mode == AppMode.personal,
          reason: 'multi-link is switched on, and does not run in advanced '
              'mode');
      expect(out.history.where((l) => !l.startsWith('#')).length, 3,
          reason: 'a header row and one row for each of the two units');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
