// The guided capture run's exits (2026-12-24 review, SET-04).
//
// The wizard borrows the raw-packet-log setting and promises CLOSED intervals
// (`mark:` … `mark_end:`). Every way out has to keep both promises: finishing,
// 「中止」, and the system back gesture — which `barrierDismissible: false` does
// not stop, and which used to close the dialog without either.
//
// CLEAN-ROOM: expectations derive from this project's own source.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

// Database waits use a barrier, not a clock (support/db_settle.dart;
// root repo docs/knowledges/flutter-test-db-timing.md).
import 'support/db_settle.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/l10n/app_localizations_en.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/diagnostics/capture_wizard.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// No radio.
class _StubBle extends BleService {
  @override
  Stream<TelemetrySample> get telemetry => const Stream<TelemetrySample>.empty();

  @override
  Stream<BleLinkState> get linkState => const Stream<BleLinkState>.empty();

  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();

  @override
  Stream<bool> get scanning => const Stream<bool>.empty();

  @override
  bool get isScanning => false;
}

/// Records the marks the wizard writes, in order, as the log lines they are.
class _RecordingConn extends ConnectionController {
  _RecordingConn(super.ble, {required super.settings});

  final List<String> lines = <String>[];

  @override
  void markCaptureState(CaptureMark mark, String label, {String? note}) =>
      lines.add(mark.logLine(label, note: note));

  @override
  void markCaptureEnd(CaptureMark mark) => lines.add(mark.endLogLine());

  @override
  void markCaptureSkipped(CaptureMark mark) =>
      lines.add(CaptureMark.skippedLogLine(mark));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  final en = AppLocalizationsEn();
  const marks = <CaptureMark>[
    CaptureMark.powerBankOutA,
    CaptureMark.powerBankIn,
  ];

  late AppServices services;
  late _RecordingConn conn;

  Future<void> boot(WidgetTester tester, {required bool loggingOn}) async {
    await tester.runAsync(() async {
      final db = await AppDatabase.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      final ble = _StubBle();
      services = await AppServices.create(appDatabase: db, ble: ble);
      trackedServices = services;
      conn = _RecordingConn(ble, settings: services.settings);
      await services.settings.setRawPacketLog(loggingOn);
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      conn.dispose();
      await tester.runAsync(services.dispose);
    });
  }

  /// Pump a page with a button that opens the wizard; tap it; let the first
  /// step open. Returns the wizard's result.
  Future<Future<bool>> open(WidgetTester tester) async {
    late Future<bool> result;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsController>.value(
              value: services.settings),
          ChangeNotifierProvider<ConnectionController>.value(value: conn),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => result = showCaptureWizard(
                  context,
                  marks: marks,
                  labelFor: (m) => m.code,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump(); // the route
    await tester.pump(); // the post-frame `_start`
    await settleTracked(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(en.captureWizardAbort), findsOneWidget,
        reason: 'the premise: the wizard is up');
    expect(conn.lines, ['mark: pb_out_a | pb_out_a'],
        reason: 'the premise: the first step is open');
    expect(services.settings.rawPacketLog, isTrue,
        reason: 'the premise: logging is on for the run');
    return result;
  }

  Future<void> settleClosed(WidgetTester tester) async {
    await tester.pump();
    await settleTracked(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('system back mid-step: logging restored, the step is closed',
      (tester) async {
    await boot(tester, loggingOn: false);
    final result = await open(tester);

    await tester.binding.handlePopRoute();
    await settleClosed(tester);

    expect(find.text(en.captureWizardAbort), findsNothing,
        reason: 'back still gets the user out');
    expect(services.settings.rawPacketLog, isFalse,
        reason: 'the wizard turned it on, so it turns it off');
    expect(conn.lines, ['mark: pb_out_a | pb_out_a', 'mark_end: pb_out_a'],
        reason: 'the interval the header promises is closed');
    expect(await result, isFalse, reason: 'an abort, not a completed run');
  });

  testWidgets('「中止」 mid-step: the same', (tester) async {
    await boot(tester, loggingOn: false);
    final result = await open(tester);

    await tester.tap(find.text(en.captureWizardAbort));
    await settleClosed(tester);

    expect(find.text(en.captureWizardAbort), findsNothing);
    expect(services.settings.rawPacketLog, isFalse);
    expect(conn.lines, ['mark: pb_out_a | pb_out_a', 'mark_end: pb_out_a']);
    expect(await result, isFalse);
  });

  testWidgets('logging that was ON before stays on after a back press',
      (tester) async {
    await boot(tester, loggingOn: true);
    final result = await open(tester);

    await tester.binding.handlePopRoute();
    await settleClosed(tester);

    expect(services.settings.rawPacketLog, isTrue,
        reason: 'the user had it on; it was never ours to switch off');
    expect(conn.lines, ['mark: pb_out_a | pb_out_a', 'mark_end: pb_out_a']);
    expect(await result, isFalse);
  });

  testWidgets('control — a completed run is unchanged: one end per step',
      (tester) async {
    await boot(tester, loggingOn: false);
    final result = await open(tester);

    for (var step = 0; step < marks.length; step++) {
      await tester.pump(kCaptureStepDwell + const Duration(seconds: 1));
      await tester.tap(find.text(en.captureWizardNext));
      await settleClosed(tester);
    }

    expect(find.text(en.captureWizardAbort), findsNothing);
    expect(services.settings.rawPacketLog, isFalse);
    expect(conn.lines, [
      'mark: pb_out_a | pb_out_a',
      'mark_end: pb_out_a',
      'mark: pb_in | pb_in',
      'mark_end: pb_in',
    ], reason: 'no second mark_end for the last step');
    expect(await result, isTrue);
  });
}
