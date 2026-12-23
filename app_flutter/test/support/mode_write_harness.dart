// A fake transport and a harness for the mode-write flows (2026-12-24
// review): 復電 / 斷電 / 上鎖 and the capacitor's self-check and restore.
//
// Same shape as the fakes in `cutoff_same_as_release_test.dart` and
// `black_box_test.dart` — record every outbound frame, answer a mode write the
// way a pack does — plus the two things those cannot do: a dealer code that has
// not arrived yet (the manual-auth path), and a primary link that changes
// identity in the middle of a flow.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/config/control_features.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db_settle.dart';

String hexOf(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

// Engineering-app capture bytes, as in `cutoff_same_as_release_test.dart`.
const authA8 = 'b82a000400a801e4db';
const authPoll = 'b82a01009326';
const modeRead = 'b82301009a26';
const releaseA8 = 'b8230001009ab82a010400a801e4da';
const lockA8 = 'b8230001019bb82a010400a801e4da';
const cutOffA8 = 'b82300010298b82a010400a801e4da';

/// True for a mode+auth write (`b8 23 00 01 …`), the frame that changes state.
bool isModeWrite(List<int> b) => hexOf(b).startsWith('b8230001');

class ModeWriteFakeBle extends BleService {
  ModeWriteFakeBle({
    required this.deviceType,
    this.dealerCode = '01680102',
    this.linkedId,
  });

  final int deviceType;
  String? dealerCode;

  /// Streamed with every sample when set. A sample with no reading at all is
  /// not "data" to the telemetry controller, so a drop would not clear it.
  double? pvlt;

  /// What [connectedDeviceId] answers — the identity of the primary link.
  String? linkedId;

  /// Answer a mode write by reporting [answerWith] (or the written mode when
  /// null), or stay silent.
  bool answerWrites = true;
  int? answerWith;

  /// Called after each write is recorded — lets a test act mid-flow.
  void Function(List<int> bytes)? onWrite;

  /// False after [simulateDrop]: writes throw as the real transport's do on a
  /// torn-down link, and nothing more is streamed.
  bool linkUp = true;

  /// A real drop as the layers above see it: `disconnected` on the link
  /// stream, and no id from the transport any more.
  void simulateDrop() {
    linkUp = false;
    linkedId = null;
    _linkOut.add(BleLinkState.disconnected);
  }

  final _telemetryOut = StreamController<TelemetrySample>.broadcast();
  final _linkOut = StreamController<BleLinkState>.broadcast();
  final List<List<int>> writes = <List<int>>[];
  int? _mode;

  @override
  String? get connectedDeviceId => linkedId;

  TelemetrySample _sample(int? mode) => TelemetrySample(
        timestamp: DateTime.now(),
        mode: mode,
        pvlt: pvlt,
        deviceType: deviceType,
        dealerCode: dealerCode,
      );

  void emitMode(int? mode) {
    _mode = mode;
    _telemetryOut.add(_sample(mode));
  }

  /// What the unit is in without having said so yet: answered by the next
  /// `0x23` read-back, not streamed now.
  void primeMode(int? mode) => _mode = mode;

  void emitLink(BleLinkState s) => _linkOut.add(s);

  @override
  Stream<TelemetrySample> get telemetry => _telemetryOut.stream;

  @override
  Stream<BleLinkState> get linkState => _linkOut.stream;

  @override
  Future<void> writeCommand(List<int> bytes, {Duration? timeout}) async {
    if (!linkUp) {
      throw StateError('writeCommand: not connected / write char unresolved');
    }
    writes.add(List<int>.unmodifiable(bytes));
    final hex = hexOf(bytes);
    if (hex.startsWith('b82301')) {
      final now = _mode;
      if (now != null) _telemetryOut.add(_sample(now));
    } else if (isModeWrite(bytes) && answerWrites) {
      emitMode(answerWith ?? bytes[4]);
    }
    onWrite?.call(bytes);
  }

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
    await _linkOut.close();
    await super.dispose();
  }
}

/// Builds the services over [ble], pumps [body] under the providers the
/// control bodies read, brings the link to `ready` and reports [mode] (null:
/// a sample with no `0x23` — not received yet). The writes list is cleared
/// before returning.
Future<AppServices> pumpModeWriteHarness(
  WidgetTester tester, {
  required ModeWriteFakeBle ble,
  required int? mode,
  required Widget body,
  ControlFeatures? controls,
}) async {
  late final AppServices s;
  await tester.runAsync(() async {
    final appDb = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    s = await AppServices.create(appDatabase: appDb, ble: ble);
  });
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await s.dispose();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        if (controls != null) Provider<ControlFeatures>.value(value: controls),
        ChangeNotifierProvider<SettingsController>.value(value: s.settings),
        ChangeNotifierProvider<DeviceController>.value(value: s.devices),
        ChangeNotifierProvider<ConnectionController>.value(value: s.connection),
        ChangeNotifierProvider<TelemetryController>.value(value: s.telemetry),
        ChangeNotifierProvider<GForceController>.value(value: s.gforce),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(body: SingleChildScrollView(child: body)),
      ),
    ),
  );
  await tester.pump();
  await tester.runAsync(() async {
    ble.emitLink(BleLinkState.ready);
    await Future<void>.delayed(Duration.zero);
    // A null mode still streams a sample: the dealer code arrives without
    // `0x23`, which is the state under test, not the manual-auth path.
    ble.emitMode(mode);
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pump();
  ble.writes.clear();
  return s;
}

/// Run a flow's auth lead and watch windows out on the fake clock.
Future<void> stepFlow(WidgetTester tester, {int times = 60}) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 600));
  }
}

/// The `mode-write:` / `write refused` lines in the diagnostic log, oldest
/// first.
Future<List<String>> diagnosticNotes(
    WidgetTester tester, AppServices s, {String prefix = ''}) async {
  final notes = await tester.runAsync(() async {
    await servicesBarrier(s);
    return [for (final e in await s.logRepo.queryLog()) e.note ?? ''];
  });
  return notes!.where((n) => n.startsWith(prefix)).toList().reversed.toList();
}
