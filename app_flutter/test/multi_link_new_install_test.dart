// design 0113 — a NEW install starts with the multi-device switch on; an
// upgrade keeps whatever the user had.
//
// 2026.12.10/002: personal mode, 自動連線 on and the switch off — all three the
// defaults — and the app never connected at launch (30 cold starts, 0 tries).
// Opening the app connects saved units only through the multi-link presence
// scan (or simple mode's last-used unit), so a new install now starts on.
//
// "New install" = the database was CREATED by this start (`createdFresh`).
// On disk "never touched" and "turned off" are both "no marker", so an
// upgrade must not be turned on (2026.11.22/002 turned it off on purpose).
//
// These tests let `AppServices.create` open the database itself (`dbPath:`),
// because that is what production does (`main.dart`); an injected database is
// the caller's own setup and gets no default (multi_link_off_test.dart).

import 'dart:async';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/config/multi_link_config.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakePrimary extends BleService {
  final _linkOut = StreamController<BleLinkState>.broadcast();
  @override
  String? get connectedDeviceId => null;
  @override
  Stream<BleLinkState> get linkState => _linkOut.stream;
  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  bool get isScanning => false;
  @override
  Future<void> dispose() async {
    await _linkOut.close();
    await super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Directory markers;
  late String dbPath;
  const marker = AckMarker(MultiLinkConfig.enabledMarker);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    dir = Directory.systemTemp.createTempSync('osb_0113_db');
    markers = Directory.systemTemp.createTempSync('osb_0113_markers');
    AckMarker.debugDirectoryOverride = markers;
    dbPath = p.join(dir.path, 'osb.db');
  });

  tearDown(() {
    AckMarker.debugDirectoryOverride = null;
    markers.deleteSync(recursive: true);
    dir.deleteSync(recursive: true);
  });

  Future<AppServices> start({bool multiLinkBuild = true}) =>
      AppServices.create(
          dbPath: dbPath,
          ble: _FakePrimary(),
          multiLinkBuild: multiLinkBuild);

  Future<void> stop(AppServices s) async {
    await s.pending.drain();
    await s.dispose();
  }

  test('AppDatabase.createdFresh: true only for the start that created it',
      () async {
    final first = await AppDatabase.open(path: dbPath);
    expect(first.createdFresh, isTrue);
    await first.close();
    final second = await AppDatabase.open(path: dbPath);
    expect(second.createdFresh, isFalse);
    await second.close();
  });

  test('a new install starts with the switch on', () async {
    final s = await start();
    expect(s.multiLink!.enabled, isTrue);
    expect(await marker.acknowledged(), isTrue,
        reason: 'written once, so the next start reads it like any other');
    await stop(s);
  });

  test('an upgrade (the database already exists) keeps the switch off',
      () async {
    final existing = await AppDatabase.open(path: dbPath);
    await existing.close();
    final s = await start();
    expect(s.multiLink!.enabled, isFalse,
        reason: '"never touched" and "turned off" look the same on disk');
    expect(await marker.acknowledged(), isFalse);
    await stop(s);
  });

  test('an upgrade keeps the switch on when the user had it on', () async {
    final existing = await AppDatabase.open(path: dbPath);
    await existing.close();
    await marker.markAcknowledged();
    final s = await start();
    expect(s.multiLink!.enabled, isTrue);
    await stop(s);
  });

  test('turned off after the first start, it stays off on the next', () async {
    final s1 = await start();
    expect(s1.multiLink!.enabled, isTrue);
    await s1.multiLink!.setEnabled(false);
    await stop(s1);
    final s2 = await start();
    expect(s2.multiLink!.enabled, isFalse,
        reason: 'only the start that CREATED the database turns it on');
    await stop(s2);
  });

  test('a build without multi-link writes no marker', () async {
    final s = await start(multiLinkBuild: false);
    expect(s.multiLink, isNull);
    expect(await marker.acknowledged(), isFalse);
    await stop(s);
  });
}
