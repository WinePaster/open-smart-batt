// Owner ruling 2026-12-24 (review Q10): the home page must not say
// 「加入第一台裝置」 while a unit is connected.
//
// THE DEFECT. Home's grid is built from SAVED devices only (design 0055,
// owner verbatim 「主頁是只有儲存的裝置才可以用」), and with none saved it is a
// single 「加入第一台裝置」 card. So the demo — which can never be saved
// (design 0097 §3.5) — and a real unit connected with 略過 on the naming
// dialog both left the app's first screen telling a user who had just
// connected that they had no device.
//
// THE RULING changes the EMPTY STATE only:
//   1. a real unsaved unit is up ⇒ 「已連線：{name}（尚未儲存）」 + 儲存 + 查看;
//   2. the demo unit is up ⇒ 「示範裝置不會留在主頁」 + 查看示範儀表板, no save;
//   3. nothing is up ⇒ unchanged.
// With anything saved the page is unchanged (out of scope), and 簡易 mode has
// no home page at all.
//
// Two harnesses: the real shell (states, transitions, navigation — the parts
// that depend on how the page is wired), and the page alone under an explicit
// text scale (layout — the shell applies its own scaling, which would make
// "2.2" mean something else).
//
// CLEAN-ROOM: expectations derive from this project's own source.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/demo/demo.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/devices/device_detail_page.dart';
import 'package:open_smart_batt/ui/home/home_page.dart';
import 'package:open_smart_batt/ui/util/orientation_policy.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/landscape_harness.dart';

/// An unsaved unit the scan would have found (not one of [kHarnessDevices]).
const _unsavedId = 'AA:BB:CC:DD:EE:42';

final _addFirst = find.text('加入第一台裝置');
final _linkedTitle = find.byKey(const ValueKey('home-linked-title'));
final _save = find.byKey(const ValueKey('home-linked-save'));
final _open = find.byKey(const ValueKey('home-linked-open'));

/// [LandscapeFakeBle] with an advertised name, so the card's {name} can be
/// driven (the base fake has none ⇒ the id, which design 0055 also allows).
class _NamedBle extends LandscapeFakeBle {
  _NamedBle(this.name);
  final String name;
  @override
  String get connectedDeviceName => connectedId == null ? '' : name;
}

/// A link that never gets past `connecting`.
class _StuckBle extends LandscapeFakeBle {
  final _link = StreamController<BleLinkState>.broadcast();
  @override
  Stream<BleLinkState> get linkState => _link.stream;
  @override
  Future<void> connect(
    String deviceId, {
    Duration? timeout,
    bool autoConnect = false,
  }) async {
    connectedId = deviceId;
    _link.add(BleLinkState.connecting);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);
  setUp(OrientationPolicy.debugReset);
  tearDown(OrientationPolicy.debugReset);

  Future<AppServices> shell(
    WidgetTester t, {
    List<SavedDevice> devices = const [],
    LandscapeFakeBle? ble,
  }) async {
    setWindow(t, Win.portrait.size);
    final s = await makeHarnessServices(t,
        devices: devices, lang: AppLang.zhHant, ble: ble);
    await pumpShell(t, s);
    return s;
  }

  group('the real shell, zero saved devices', () {
    testWidgets('3. nothing linked ⇒ the add card, unchanged', (t) async {
      await shell(t);
      expect(_addFirst, findsOneWidget);
      expect(_linkedTitle, findsNothing);
    });

    testWidgets('1. an unsaved unit comes up ⇒ the card changes; it drops ⇒ '
        'back', (t) async {
      final s = await shell(t);
      expect(_addFirst, findsOneWidget);

      await linkWithTelemetry(t, s, _unsavedId, kTypeBattery);
      expect(_addFirst, findsNothing,
          reason: 'a connected user must not be told to add a first device');
      // design 0055 §4.2: no advertised name ⇒ the id (a MAC, in full).
      expect(find.text('已連線：$_unsavedId（尚未儲存）'), findsOneWidget);
      expect(find.text('儲存後會出現在主頁'), findsOneWidget);
      expect(_save, findsOneWidget);
      expect(_open, findsOneWidget);
      expect(find.text('查看'), findsOneWidget);

      await t.runAsync(() => s.connection.disconnect());
      await settleHarness(t);
      expect(_linkedTitle, findsNothing);
      expect(_addFirst, findsOneWidget);
    });

    testWidgets('1. the advertised name is used, never 未命名', (t) async {
      final s = await shell(t, ble: _NamedBle('RCE-BATT'));
      await linkWithTelemetry(t, s, _unsavedId, kTypeBattery);
      expect(find.text('已連線：RCE-BATT（尚未儲存）'), findsOneWidget);
      expect(find.textContaining('未命名'), findsNothing);
    });

    testWidgets('1. while the link is still coming up it says nothing new',
        (t) async {
      // 「已連線」 over a link that is not up would be false one state earlier.
      final s = await shell(t, ble: _StuckBle());
      await t.runAsync(() => s.connection.connect(_unsavedId));
      await settleHarness(t);
      expect(s.connection.connectedDeviceId, _unsavedId,
          reason: 'the id is known while connecting — which is exactly why '
              'the card must not key on it alone');
      expect(s.connection.isOnline, isFalse);
      expect(_linkedTitle, findsNothing);
      expect(_addFirst, findsOneWidget);
    });

    testWidgets('1. 儲存 runs the save flow ⇒ the normal home appears',
        (t) async {
      final s = await shell(t);
      await linkWithTelemetry(t, s, _unsavedId, kTypeBattery);
      await t.tap(_save);
      await t.pumpAndSettle();
      // design 0055's own dialog, the same one the list and the device page
      // use.
      expect(find.byType(TextField), findsOneWidget);
      await t.enterText(find.byType(TextField), '我的電池');
      await t.tap(find.text('儲存別名'));
      await settleHarness(t);

      expect(s.devices.isSaved(_unsavedId), isTrue);
      expect(_linkedTitle, findsNothing);
      expect(_addFirst, findsNothing);
      expect(find.text('我的電池'), findsWidgets,
          reason: 'the saved unit now has its own home tile (design 0055)');
    });

    testWidgets('1. 略過 on that dialog keeps the card', (t) async {
      final s = await shell(t);
      await linkWithTelemetry(t, s, _unsavedId, kTypeBattery);
      await t.tap(_save);
      await t.pumpAndSettle();
      await t.tap(find.text('略過'));
      await settleHarness(t);
      expect(s.devices.isSaved(_unsavedId), isFalse);
      expect(_linkedTitle, findsOneWidget);
    });

    testWidgets('1. 查看 opens that unit\'s page, titled by its name',
        (t) async {
      final s = await shell(t, ble: _NamedBle('RCE-BATT'));
      await linkWithTelemetry(t, s, _unsavedId, kTypeBattery);
      await t.tap(_open);
      await settleHarness(t);
      final page = t.widget<DeviceDetailPage>(find.byType(DeviceDetailPage));
      expect(page.deviceId, _unsavedId);
      expect(page.fallbackName, 'RCE-BATT',
          reason: 'an unsaved unit\'s only name travels with the push '
              '(design 0055 §4.2)');
    });

    testWidgets('2. the demo ⇒ its own line, one button, no save', (t) async {
      final s = await shell(t);
      await t.runAsync(() => s.connection.connect(DemoKind.battery.id));
      await settleHarness(t);
      expect(_addFirst, findsNothing);
      expect(find.text('示範裝置不會留在主頁'), findsOneWidget);
      expect(find.text('查看示範儀表板'), findsOneWidget);
      expect(_save, findsNothing,
          reason: 'a demo unit is never saved (design 0097 §3.5)');

      await t.tap(_open);
      await settleHarness(t);
      final page = t.widget<DeviceDetailPage>(find.byType(DeviceDetailPage));
      expect(page.deviceId, DemoKind.battery.id);
    });
  });

  group('out of scope stays as it was', () {
    testWidgets('one saved unit + an unsaved one linked ⇒ no new card',
        (t) async {
      final s = await shell(t, devices: [kHarnessDevices.first]);
      await linkWithTelemetry(t, s, _unsavedId, kTypeBattery);
      expect(_linkedTitle, findsNothing);
      expect(find.text(kHarnessDevices.first.alias), findsWidgets);
    });

    testWidgets('簡易 mode has no home page, so no card either', (t) async {
      final s = await shell(t);
      await t.runAsync(() => s.settings.setMode(AppMode.advanced));
      await settleHarness(t);
      await linkWithTelemetry(t, s, _unsavedId, kTypeBattery);
      expect(find.byType(HomePage), findsNothing);
      expect(_linkedTitle, findsNothing);
    });
  });

  group('layout: 320 pt wide, large text', () {
    const longName = 'RCE-BATT-SUPER-LONG-ADVERTISED-NAME-0123456789';

    Future<AppServices> page(WidgetTester t, double scale,
        {String name = longName, bool demo = false}) async {
      t.view.physicalSize = const Size(320, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = await makeHarnessServices(t,
          devices: const [], lang: AppLang.zhHant, ble: _NamedBle(name));
      await t.runAsync(() => s.connection
          .connect(demo ? DemoKind.battery.id : _unsavedId));
      await t.pumpWidget(
        MultiProvider(
          providers: [
            Provider<AppServices>.value(value: s),
            Provider<BleService>.value(value: s.ble),
            ChangeNotifierProvider<SettingsController>.value(
                value: s.settings),
            ChangeNotifierProvider<DeviceController>.value(value: s.devices),
            ChangeNotifierProvider<ConnectionController>.value(
                value: s.connection),
            ChangeNotifierProvider<TelemetryController>.value(
                value: s.telemetry),
            ChangeNotifierProvider<GForceController>.value(value: s.gforce),
            ChangeNotifierProvider<GpsSpeedController>.value(value: s.speed),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(body: HomePage(onOpenDetail: (_) {})),
          ),
        ),
      );
      await settleHarness(t);
      addTearDown(() async {
        await t.runAsync(() => s.pending.drain());
        await t.pumpWidget(const SizedBox());
      });
      return s;
    }

    for (final scale in [1.0, 1.6, 2.2]) {
      testWidgets('×$scale: no overflow, buttons ≥ 40 pt, inside the screen',
          (t) async {
        await page(t, scale);
        expect(t.takeException(), isNull);
        expect(_linkedTitle, findsOneWidget);
        final screen = Offset.zero & const Size(320, 900);
        for (final b in [_save, _open]) {
          final r = t.getRect(b);
          expect(r.height, greaterThanOrEqualTo(40), reason: 'FB-70 floor');
          expect(screen.contains(r.topLeft) && screen.contains(r.bottomRight),
              isTrue,
              reason: 'a long name must not push the buttons off the card');
        }
        // The long name shortens rather than wrapping without end.
        final title = t.widget<Text>(_linkedTitle);
        expect(title.maxLines, isNotNull);
        expect(title.overflow, TextOverflow.ellipsis);
      });

      testWidgets('×$scale demo: no overflow, the button ≥ 40 pt', (t) async {
        await page(t, scale, demo: true);
        expect(t.takeException(), isNull);
        expect(find.text('查看示範儀表板'), findsOneWidget);
        final r = t.getRect(_open);
        expect(r.height, greaterThanOrEqualTo(40));
        expect(r.right, lessThanOrEqualTo(320));
      });
    }
  });
}
