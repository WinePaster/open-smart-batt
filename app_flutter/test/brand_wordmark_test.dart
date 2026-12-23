// Owner ruling 2026-12-24 (review Q7): the brand mark and the disclaimer's
// edition line come from the injected [AppConfig], not from literals.
//
// WHY. The pro build mirrors this code and injects its own `AppConfig`
// (design 0092), but the app-bar mark and the first-run disclaimer were both
// written out as 'OPENSMARTBATT', and the disclaimer's edition line read
// `disclaimerCommunityEdition` unconditionally. So a pro build said
// 社群自救版 on its very first screen while its own Settings said 專業版.
//
// Two halves, and both matter:
//   * the DEFAULT must draw exactly what the open build drew before — the
//     existing `widget_test` / `landscape_shell_test` already find
//     'OPENSMARTBATT' and are left untouched; this file restates it next to
//     the pro case so a drift in the default shows up here too;
//   * an injected pro config must reach BOTH places, because a mark that
//     changed on the bar and not on the disclaimer is the same mismatch one
//     screen along.
//
// CLEAN-ROOM: expectations derive from this project's own source.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/config/app_config.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/l10n/app_localizations_en.dart';
import 'package:open_smart_batt/l10n/app_localizations_zh.dart';
import 'package:open_smart_batt/main.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/util/orientation_policy.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/landscape_harness.dart';

const _pro = AppConfig(
  appName: 'OSB Pro',
  edition: AppEdition.pro,
  projectUrl: 'https://example.invalid/pro',
  updateRepo: null,
  wordmark: 'OSB PRO',
);

/// The disclaimer, opened the way Settings re-opens it, under [config].
Future<void> _pumpDisclaimer(
  WidgetTester t, {
  AppConfig? config,
  Locale locale = const Locale('zh'),
}) async {
  final app = MaterialApp(
    theme: AppTheme.light(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: locale,
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => showCommunityDisclaimer(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await t.pumpWidget(
    config == null ? app : AppConfigScope(config: config, child: app),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

/// The real shell under [config] (portrait: the mark is in the app bar).
Future<void> _pumpShell(WidgetTester t, AppConfig config) async {
  setWindow(t, Win.portrait.size);
  final s = await makeHarnessServices(t);
  await t.pumpWidget(OpenSmartBattApp(services: s, config: config));
  await settleHarness(t);
  addTearDown(() async {
    await t.runAsync(() => s.pending.drain());
    await t.pumpWidget(const SizedBox());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);
  setUp(OrientationPolicy.debugReset);
  tearDown(OrientationPolicy.debugReset);

  group('the field', () {
    test('defaults to the open mark, so existing configs are unchanged', () {
      expect(AppConfig.open.wordmark, 'OPENSMARTBATT');
      expect(AppConfig.openPlay.wordmark, 'OPENSMARTBATT');
      const bare = AppConfig(
        appName: 'X',
        edition: AppEdition.community,
        projectUrl: 'https://example.invalid',
        updateRepo: null,
      );
      expect(bare.wordmark, 'OPENSMARTBATT');
    });

    test('the pro edition line is its own string, in both languages', () {
      expect(AppLocalizationsZh().disclaimerProEdition, '專業版 · PRO EDITION');
      expect(AppLocalizationsEn().disclaimerProEdition, 'PRO EDITION');
      // The community line stays exactly what it was.
      expect(AppLocalizationsZh().disclaimerCommunityEdition,
          '社群自救版 · COMMUNITY EDITION');
    });
  });

  group('the disclaimer', () {
    testWidgets('no scope ⇒ the open mark and the community line', (t) async {
      await _pumpDisclaimer(t);
      expect(find.text('OPENSMARTBATT'), findsOneWidget);
      expect(find.text('社群自救版 · COMMUNITY EDITION'), findsOneWidget);
      expect(find.text('專業版 · PRO EDITION'), findsNothing);
    });

    testWidgets('pro config ⇒ its mark and the pro line, zh', (t) async {
      await _pumpDisclaimer(t, config: _pro);
      expect(find.text('OSB PRO'), findsOneWidget);
      expect(find.text('專業版 · PRO EDITION'), findsOneWidget);
      expect(find.text('OPENSMARTBATT'), findsNothing);
      expect(find.textContaining('社群自救版'), findsNothing,
          reason: 'a pro build must not call itself the community edition');
    });

    testWidgets('pro config ⇒ the pro line, en', (t) async {
      await _pumpDisclaimer(t, config: _pro, locale: const Locale('en'));
      expect(find.text('OSB PRO'), findsOneWidget);
      expect(find.text('PRO EDITION'), findsOneWidget);
      expect(find.textContaining('COMMUNITY'), findsNothing);
    });
  });

  group('the app-bar brand row', () {
    testWidgets('open config ⇒ OPENSMARTBATT', (t) async {
      await _pumpShell(t, AppConfig.open);
      expect(find.text('OPENSMARTBATT'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('pro config ⇒ its own mark', (t) async {
      await _pumpShell(t, _pro);
      expect(find.text('OSB PRO'), findsOneWidget);
      expect(find.text('OPENSMARTBATT'), findsNothing);
      expect(t.takeException(), isNull);
    });
  });
}
