// Design 0077 rebind and the settings controller's copy of the home layout
// (2026-12-24 review).
//
// `DeviceRepo.rebind` moves the home tiles in the DATABASE, in the transaction
// that re-keys the saved record (`schema_v23_rebind_test.dart` pins that half).
// But `SettingsController` holds its own copy of the layout and saves the whole
// settings row from it (INSERT OR REPLACE). Before the fix nothing told it, so:
//
//   * the unit's tile vanished from a custom home for the rest of the session
//     — the copy on screen still named the retired id, which is no longer a
//     saved unit;
//   * the next save of ANY setting wrote the old ids back, and the rebind's
//     move of the layout was lost for good.
//
// These go through `AppServices`, so they also pin the wiring: a
// `DeviceController` built without the settings controller would pass a test
// that constructed the two by hand.
//
// CLEAN-ROOM: expectations derive from this project's own source and the
// review.
import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

/// Inert BleService: nothing here reaches the plugin channel.
class _StubBle extends BleService {
  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();

  @override
  Stream<bool> get scanning => const Stream<bool>.empty();

  @override
  bool get isScanning => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late AppServices services;

  setUp(() async {
    final db = await AppDatabase.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    services = await AppServices.create(appDatabase: db, ble: _StubBle());
  });

  tearDown(() async => services.dispose());

  List<String?> idsOf(String? encoded) =>
      [for (final t in HomeLayout.decode(encoded)!.tiles) t.deviceId];

  Future<String?> persisted() async =>
      (await SettingsRepo(services.appDb.db).loadSettings()).homeLayout;

  /// A saved unit under its old id, and a custom home that pins it.
  Future<void> arrange() async {
    await services.devices
        .save(const SavedDevice(id: 'OLD', alias: 'bike', mac: 'AA:BB'));
    await services.settings.setHomeLayout(HomeLayout(const [
      HomeTile.device('OLD'),
      HomeTile.device('OTHER'),
    ]).encode());
  }

  test('after a rebind the in-memory layout names the new id', () async {
    await arrange();

    expect(await services.devices.rebind('OLD', 'NEW'), isTrue);

    expect(idsOf(services.settings.homeLayout), ['NEW', 'OTHER'],
        reason: 'the copy the home grid draws from must follow the unit, or '
            'its card is a ghost for the rest of the session');
    expect(idsOf(await persisted()), ['NEW', 'OTHER']);
  });

  test('🔴 an unrelated setting saved after the rebind keeps the new id',
      () async {
    // THE REGRESSION LOCK the review asked for: the settings row is written
    // whole, so any save starting from a stale copy undoes the move.
    await arrange();
    await services.devices.rebind('OLD', 'NEW');

    await services.settings.setThemeMode(AppThemeMode.dark);

    expect(services.settings.themeMode, AppThemeMode.dark,
        reason: 'precondition: the unrelated save really happened');
    expect(idsOf(await persisted()), ['NEW', 'OTHER'],
        reason: 'a theme change must not write the retired id back');
    expect(idsOf(services.settings.homeLayout), ['NEW', 'OTHER']);
  });

  test('the in-memory move is in place before the rebind call returns '
      'control to anything else', () async {
    // The ordering claim in `DeviceController.rebind`: no await between the
    // commit and the in-memory move. A listener on the settings controller
    // sees the moved layout no later than the device list's reload.
    await arrange();
    List<String?>? atDeviceReload;
    void onDevices() =>
        atDeviceReload ??= idsOf(services.settings.homeLayout);
    services.devices.addListener(onDevices);
    addTearDown(() => services.devices.removeListener(onDevices));

    await services.devices.rebind('OLD', 'NEW');

    expect(atDeviceReload, ['NEW', 'OTHER'],
        reason: 'by the time the device list says NEW exists, the layout '
            'already points at it');
  });

  test('a refused rebind leaves the layout alone', () async {
    await arrange();
    await services.devices.save(const SavedDevice(id: 'NEW', alias: 'taken'));

    expect(await services.devices.rebind('OLD', 'NEW'), isFalse,
        reason: 'R5 — the target id already has a record');

    expect(idsOf(services.settings.homeLayout), ['OLD', 'OTHER']);
    expect(idsOf(await persisted()), ['OLD', 'OTHER']);
  });
}
