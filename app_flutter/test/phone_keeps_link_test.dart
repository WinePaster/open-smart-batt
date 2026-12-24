// A unit asked for with `autoConnect` stays on the plugin's list until
// `disconnect()` is called on it, whatever became of the link it was asked for:
// the phone is asked for it again after every drop and whenever the radio comes
// on. 2026-12-24 review: once the link was gone, nothing in the app called
// that, so the phone reconnected units the app had given up on.
//
// The app's BleService and the plugin's Dart code are the real ones here.
// When the controller asks for it is radio_off_test.dart.
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart'
    show BmAdapterStateEnum;
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/ble/ble.dart';

import 'support/fake_ios.dart';

const on = BmAdapterStateEnum.on;
const off = BmAdapterStateEnum.off;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ios = FakeIos();
  late BleService ble;
  late BleLinkState link;

  setUpAll(ios.install);

  setUp(() async {
    ios.setRadio(on);
    await quiet();
    ble = BleService();
    link = BleLinkState.disconnected;
    ble.linkState.listen((s) => link = s);
  });

  tearDown(() async {
    await ble.disconnect();
    await ble.dispose();
  });

  /// [id] was asked for with `autoConnect`, came up, and is out of range again:
  /// the app has no link left, the phone is waiting for the unit.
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
}
