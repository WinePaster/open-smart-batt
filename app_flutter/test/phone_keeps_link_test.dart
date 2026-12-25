// The phone must not hold a link the app does not show. 2026-12-24 review: it
// did, in two ways.
//
// A unit asked for with `autoConnect` stays on the plugin's list until
// `disconnect()` is called on it, whatever became of the link it was asked for:
// the phone is asked for it again after every drop and whenever the radio comes
// on. Once the link was gone, nothing in the app called that, so the phone
// reconnected units the app had given up on.
//
// And when iOS ends the app it keeps the app's links and hands them to the next
// launch, where nobody asked for them.
//
// The app's BleService and the plugin's Dart code are the real ones here. What
// the controllers decide is in radio_off_test.dart and kept_links_test.dart.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart'
    show BmAdapterStateEnum;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/config/multi_link_config.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';

import 'support/fake_ios.dart';

const on = BmAdapterStateEnum.on;
const off = BmAdapterStateEnum.off;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ios = FakeIos();
  setUpAll(() async {
    sqfliteFfiInit();
    await ios.install();
  });

  setUp(() async {
    ios.setRadio(on);
    await quiet();
  });

  group('a unit the app asked for', () {
    late BleService ble;
    late BleLinkState link;

    setUp(() {
      ble = BleService();
      link = BleLinkState.disconnected;
      ble.linkState.listen((s) => link = s);
    });

    tearDown(() async {
      await ble.disconnect();
      await ble.dispose();
    });

    /// [id] was asked for with `autoConnect`, came up, and is out of range
    /// again: the app has no link left, the phone is waiting for the unit.
    Future<void> lost(String id) async {
      ios.inRange.add(id);
      await ble.connect(id, autoConnect: true);
      expect(await comes(() => link == BleLinkState.ready), isTrue);
      ios.goesOutOfRange(id);
      expect(await comes(() => link == BleLinkState.disconnected), isTrue);
      await quiet();
      ios.calls.clear();
    }

    test('the phone brings such a unit back by itself', () async {
      await lost('A1');
      ios.comesInRange('A1');
      expect(await comes(() => ios.connected.contains('A1')), isTrue);
      expect(link, BleLinkState.disconnected, reason: 'and nobody here reads it');
    });

    test('disconnect takes that back, with no link left to end', () async {
      await lost('A2');
      await ble.disconnect();
      ios.comesInRange('A2');
      await quiet();
      expect(ios.connected, isEmpty);
    });

    test('and lets the unit go if the phone has it already', () async {
      await lost('A3');
      ios.comesInRange('A3');
      await comes(() => ios.connected.contains('A3'));
      await ble.disconnect();
      expect(await comes(() => ios.connected.isEmpty), isTrue);
      await quiet();
      expect(ios.connected, isEmpty, reason: 'it is still in range');
    });

    test('also when the radio was off and iOS refused to look for it', () async {
      ios.inRange.add('A4');
      ios.setRadio(off);
      await quiet();
      await expectLater(ble.connect('A4', autoConnect: true), throwsA(anything));
      await ble.withdrawAutoConnect();
      ios.setRadio(on);
      await quiet();
      expect(ios.connected, isEmpty);
    });

    test('without that, the radio coming on is enough', () async {
      ios.inRange.add('A5');
      ios.setRadio(off);
      await quiet();
      await expectLater(ble.connect('A5', autoConnect: true), throwsA(anything));
      ios.setRadio(on);
      expect(await comes(() => ios.connected.contains('A5')), isTrue);
    });

    test('asked for again by then, the link is one the app reads', () async {
      ios.inRange.add('A9');
      ios.setRadio(off);
      await quiet();
      await expectLater(ble.connect('A9', autoConnect: true), throwsA(anything));
      ios.setRadio(on);
      expect(await comes(() => ios.connected.contains('A9')), isTrue);
      await ble.connect('A9', autoConnect: true);
      expect(await comes(() => link == BleLinkState.ready), isTrue);
    });

    test('a connect to another unit takes it back', () async {
      await lost('A6');
      ios.inRange.add('B6');
      await ble.connect('B6');
      expect(ios.calls, ['disconnect A6', 'connect B6']);
      ios.comesInRange('A6');
      await quiet();
      expect(ios.connected, {'B6'});
    });

    // The plugin runs one connect at a time. With another unit's in front, the
    // phone is told to let go of A 10 s after the tap on B.
    test('the next unit does not wait for that: the tap shows, and the last '
        'tap wins', () async {
      await lost('C1');
      ios.inRange.addAll({'C2', 'C3'});
      final first = ble.connect('C2').catchError((Object _) {});
      await Future<void>.delayed(Duration.zero);
      expect(link, BleLinkState.connecting);
      await Future.wait([first, ble.connect('C3')]);
      expect(await comes(() => link == BleLinkState.ready), isTrue);
      await quiet();
      expect(ble.connectedDeviceId, 'C3');
      expect(ios.connected, {'C3'});
    });

    // 2026-12-25: the phone went on holding the first, which the app called not
    // connected, until the app was closed.
    test('of two units tapped one after the other it holds the last', () async {
      ios.inRange.addAll({'D1', 'D2', 'D3'});
      await ble.connect('D1');
      expect(await comes(() => link == BleLinkState.ready), isTrue);
      ios.calls.clear();
      final first = ble.connect('D2');
      await Future<void>.delayed(Duration.zero);
      await Future.wait([first, ble.connect('D3')]);
      expect(await comes(() => link == BleLinkState.ready), isTrue);
      await quiet();
      expect(ios.connected, {'D3'});
      expect(ios.calls, isNot(contains('connect D2')));
    });

    test('and a disconnect after it ends that one', () async {
      await lost('C4');
      ios.inRange.add('C5');
      final next = ble.connect('C5').catchError((Object _) {});
      await Future<void>.delayed(Duration.zero);
      await ble.disconnect();
      await next;
      await quiet();
      expect(link, BleLinkState.disconnected);
      expect(ios.connected, isEmpty);
    });

    test('a connect to the same unit does not: the phone goes on waiting',
        () async {
      await lost('A7');
      await ble.connect('A7', autoConnect: true);
      expect(ios.calls, isNot(contains('disconnect A7')));
      ios.comesInRange('A7');
      expect(await comes(() => link == BleLinkState.ready), isTrue);
    });

    test('withdrawAutoConnect is not for a link that is up, or on its way',
        () async {
      await ble.connect('A8', autoConnect: true);
      await ble.withdrawAutoConnect();
      ios.comesInRange('A8');
      expect(await comes(() => link == BleLinkState.ready), isTrue);
      await ble.withdrawAutoConnect();
      await quiet();
      expect(link, BleLinkState.ready);
      expect(ios.connected, {'A8'});
      await ble.disconnect();
      await quiet();
      expect(ios.connected, isEmpty);
    });
  });

  group('what iOS kept when it ended the app', () {
    late BleService ble;
    late List<void> told;

    setUp(() {
      ble = BleService();
      told = [];
      ble.onKeptLink.listen(told.add);
    });

    tearDown(() async {
      await ble.disconnect();
      await ble.dispose();
    });

    test('a link that is up is known to the plugin and carries nothing',
        () async {
      ios.restore(up: {'R1'});
      await quiet();
      expect(ble.keptLinks, ['R1']);
      expect(told, hasLength(1));
      expect(ble.currentState, BleLinkState.disconnected);
      await ble.dropKeptLink('R1');
      await quiet();
      expect(ios.connected, isEmpty);
      expect(ble.keptLinks, isEmpty);
    });

    test('connect makes it a link like any other', () async {
      for (final (id, auto) in [('R2', true), ('R3', false)]) {
        ios.restore(up: {id});
        ios.setRadio(on);
        await quiet();
        await ble.connect(id, autoConnect: auto);
        expect(ble.keptLinks, isEmpty, reason: 'from here on it is asked for');
        expect(await comes(() => ble.currentState == BleLinkState.ready), isTrue,
            reason: id);
        await ble.disconnect();
        await quiet();
        expect(ios.connected, isEmpty);
      }
    });

    test('but not one that was called off before it got there', () async {
      ios.restore(up: {'R6'});
      ios.setRadio(on);
      ios.inRange.add('R7');
      await quiet();
      for (final next in [() => ble.connect('R7'), ble.disconnect]) {
        final done = ble.connect('R6');
        await next();
        await done;
        expect(ble.keptLinks, ['R6'], reason: 'somebody still has to see to it');
      }
      await ble.dropKeptLink('R6');
    });

    test('a connect that was pending is known once it has come through',
        () async {
      ios.restore(waiting: {'R4'});
      ios.setRadio(on);
      await quiet();
      expect(ble.keptLinks, isEmpty);
      ios.comesInRange('R4');
      expect(await comes(() => told.isNotEmpty), isTrue);
      expect(ble.keptLinks, ['R4']);
      ios.goesOutOfRange('R4');
      expect(await comes(() => ble.keptLinks.isEmpty), isTrue);
      await quiet();
      expect(told, hasLength(1), reason: 'there is nothing to take over');
    });

    test('a link another BleService here has asked for is not one of them',
        () async {
      ios.inRange.add('R5');
      final other = BleService();
      await other.connect('R5');
      expect(await comes(() => other.currentState == BleLinkState.ready), isTrue);
      expect(ble.keptLinks, isEmpty);
      expect(told, isEmpty);
      await other.disconnect();
      await other.dispose();
    });
  });

  group('the next launch', () {
    late AppServices s;
    late Directory markers;

    setUp(() {
      markers = Directory.systemTemp.createTempSync('osb_ios');
      AckMarker.debugDirectoryOverride = markers;
    });

    tearDown(() async {
      debugDefaultTargetPlatformOverride = null;
      await s.connection.disconnect();
      await s.pending.drain();
      await s.dispose();
      AckMarker.debugDirectoryOverride = null;
      markers.deleteSync(recursive: true);
      await quiet();
      expect(ios.connected, isEmpty, reason: 'ended like any other link');
    });

    /// iOS starts the app again, with [saved] in it, and turns the radio on.
    /// [early]: the radio is on before the app has read its database.
    Future<void> launch(List<String> saved,
        {AppMode mode = AppMode.personal,
        bool autoReconnect = true,
        bool early = false,
        String? waitedFor}) async {
      final db = await AppDatabase.open(
          path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await SettingsRepo(db.db).saveSettings(AppSettings.defaults
          .copyWith(mode: mode, autoReconnect: autoReconnect));
      for (final (i, id) in saved.indexed) {
        await DeviceRepo(db.db).upsertSavedDevice(SavedDevice(
            id: id,
            alias: id,
            name: 'RCE-X',
            productClass: ProductClass.smartBattery,
            lastSeen: DateTime(2026, 12, 24, 12 - i)));
      }
      if (waitedFor != null) {
        await AutoConnectArmRepo(db.db).write(AutoConnectArm(
            deviceId: waitedFor,
            armedAt: DateTime.now().subtract(const Duration(days: 3))));
      }
      await const AckMarker(MultiLinkConfig.enabledMarker).markAcknowledged();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      if (early) ios.setRadio(on);
      s = await AppServices.create(
          appDatabase: db,
          ble: BleService(),
          multiLinkBuild: true,
          multiLinkBleFactory: BleService.new);
      ios.setRadio(on);
    }

    Set<String> shown() => {
          if (s.connection.isOnline) s.connection.connectedDeviceId!,
          ...s.multiLink!.onlineIds,
        };

    test('shows the unit it was connected to', () async {
      ios.restore(up: {'S1'});
      await launch(['S1'], mode: AppMode.advanced);
      expect(await comes(() => shown().contains('S1')), isTrue);
    });

    test('shows all of them, when there were several', () async {
      ios.restore(up: {'S2', 'S3', 'S4'});
      await launch(['S2', 'S3', 'S4']);
      expect(await comes(() => shown().length == 3), isTrue,
          reason: 'shown: ${shown()}');
      expect(s.connection.connectedDeviceId, 'S2');
      expect(ios.connected, {'S2', 'S3', 'S4'});
    });

    test('also when the radio is on before the app is ready', () async {
      ios.restore(up: {'T2', 'T3', 'T4'});
      ios.calls.clear();
      await launch(['T2', 'T3', 'T4'], early: true);
      expect(await comes(() => shown().length == 3), isTrue,
          reason: 'shown: ${shown()}');
      expect(ios.calls.where((c) => c.startsWith('disconnect')), isEmpty);
    });

    test('shows the one that comes back hours later', () async {
      ios.restore(waiting: {'S5'});
      await launch(['S5']);
      await quiet();
      expect(shown(), isEmpty);
      ios.comesInRange('S5');
      expect(await comes(() => shown().contains('S5')), isTrue);
    });

    test('shows the one it has waited for since last weekend', () async {
      ios.restore(up: {'S6'});
      await launch(['S7', 'S6'], waitedFor: 'S6');
      expect(await comes(() => shown().contains('S6')), isTrue);
      expect(s.connection.connectedDeviceId, 'S6');
    });

    test('has the phone let go when the app may not connect by itself',
        () async {
      ios.restore(up: {'S8'});
      await launch(['S8'], autoReconnect: false);
      expect(await comes(() => ios.connected.isEmpty), isTrue);
      expect(shown(), isEmpty);
    });
  });
}
