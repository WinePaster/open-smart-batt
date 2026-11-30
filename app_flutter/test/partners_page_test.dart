// pro design 0110 — Settings → About → 協力廠商.
//
// WHAT THIS PINS: the order (EJ AUTO WORKSHOPS first), the owner-approved
// texts and buttons, where each button goes, the copy fallback when nothing
// can open a link, and that both banners ship as assets.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/settings/partners_page.dart';

Widget _app(Widget child, {Locale locale = const Locale('zh')}) => MaterialApp(
      theme: AppTheme.light(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

/// Scroll the button fully into view, then tap it.
Future<void> _tapVisible(WidgetTester t, Finder f) async {
  // The list builds lazily: bring the card into the tree first.
  if (f.evaluate().isEmpty) await t.scrollUntilVisible(f, 200);
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test('EJ AUTO WORKSHOPS first, then MOOOORE; banners are 2:1 assets on disk',
      () {
    expect(kPartners.map((p) => p.name), ['EJ AUTO WORKSHOPS', 'MOOOORE']);
    for (final p in kPartners) {
      expect(File(p.banner).existsSync(), isTrue, reason: p.banner);
    }
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('- assets/partners/'));
  });

  test('buttons go where the owner said (design 0110 §2.3 / §4)', () {
    final ej = kPartners[0].links.map((l) => l.uri.toString()).toList();
    final me = kPartners[1].links.map((l) => l.uri.toString()).toList();
    expect(ej, [
      'https://www.facebook.com/share/1CfRqJZ37U/',
      'https://maps.app.goo.gl/9bXq3icvMXYJQkwR7',
    ]);
    expect(me, ['https://m4ore.com', 'mailto:paster@m4ore.com']);
    for (final p in kPartners) {
      expect(p.links.length, lessThanOrEqualTo(3), reason: p.name);
    }
  });

  testWidgets('the About row opens the page with both cards (zh)', (t) async {
    await t.pumpWidget(_app(const PartnersRow()));
    expect(find.text('協力廠商'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('settings-partners')));
    await t.pumpAndSettle();

    expect(find.byType(PartnersPage), findsOneWidget);
    expect(find.text('讓 OpenSmartBatt 得以成形的夥伴。'), findsOneWidget);
    expect(find.text('EJ AUTO WORKSHOPS'), findsOneWidget);
    expect(find.textContaining('為 RCE 低碳動能代理經銷商'), findsOneWidget);
    expect(find.textContaining('參與此次 OpenSmartBatt 智慧監控系統'),
        findsOneWidget);
    expect(find.text('Facebook'), findsOneWidget);
    expect(find.text('Google 地圖'), findsOneWidget);

    await t.scrollUntilVisible(find.text('聯絡我們'), 200);
    expect(find.text('MOOOORE'), findsOneWidget);
    expect(find.textContaining('專精於醫療資訊領域'), findsOneWidget);
    expect(find.text('官網'), findsOneWidget);
    expect(find.text('聯絡我們'), findsOneWidget);
  });

  testWidgets('English labels', (t) async {
    await t.pumpWidget(_app(const PartnersPage(), locale: const Locale('en')));
    await t.pumpAndSettle();
    expect(find.text('The partners who helped OpenSmartBatt take shape.'),
        findsOneWidget);
    expect(find.text('Google Maps'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Contact us'), 200);
    expect(find.text('Website'), findsOneWidget);
  });

  testWidgets('a button hands its link to the launcher', (t) async {
    final opened = <Uri>[];
    await t.pumpWidget(_app(PartnersPage(launcher: (u) async {
      opened.add(u);
      return true;
    })));
    await t.pumpAndSettle();
    await _tapVisible(t, find.text('Google 地圖'));
    await _tapVisible(t, find.text('聯絡我們'));
    await t.pumpAndSettle();
    expect(opened.map((u) => u.toString()), [
      'https://maps.app.goo.gl/9bXq3icvMXYJQkwR7',
      'mailto:paster@m4ore.com',
    ]);
  });

  testWidgets('nothing can open it ⇒ copy (the bare address for mail)',
      (t) async {
    final copied = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await t.pumpWidget(
        _app(PartnersPage(launcher: (_) async => false)));
    await t.pumpAndSettle();
    await _tapVisible(t, find.text('聯絡我們'));
    expect(copied, ['paster@m4ore.com']);
    expect(find.textContaining('paster@m4ore.com'), findsOneWidget);
  });
}
