// design 0117 — text takes the darker colour, and nothing else does.
//
// 🔴 Everything here runs in the TEAL theme. In amber, `warn` and the accent
// are one colour, so text that wrongly followed the user's theme would look
// right in every assertion.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/dashboard/display_modules.dart';
import 'package:open_smart_batt/ui/dashboard/live_trend_chart_core.dart';
import 'package:open_smart_batt/ui/dashboard/power_flow.dart';
import 'package:open_smart_batt/ui/dashboard/pvlt_gauge.dart';
import 'package:open_smart_batt/ui/dashboard/readout_grid.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';
import 'package:open_smart_batt/ui/history/history_chart_core.dart';
import 'package:open_smart_batt/ui/widgets/industrial.dart';

const _teal = AccentTheme.teal;
final _text = AppTextColors.light(_teal);

void main() {
  Future<void> pump(WidgetTester tester, WidgetBuilder build,
          {ThemeData? theme}) =>
      tester.pumpWidget(MaterialApp(
        theme: theme ?? AppTheme.light(accent: _teal),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('zh'),
        home: Scaffold(body: Builder(builder: build)),
      ));

  /// The colour [text] is actually drawn in, defaults and themes included.
  Color? drawn(WidgetTester tester, Finder text) => tester
      .widget<RichText>(
          find.descendant(of: text, matching: find.byType(RichText)).first)
      .text
      .style
      ?.color;
  Color? icon(WidgetTester tester, IconData i) =>
      tester.widget<Icon>(find.byIcon(i)).color;
  Color frame(WidgetTester tester, Finder inside) =>
      ((tester
                  .widget<Container>(find
                      .ancestor(of: inside, matching: find.byType(Container))
                      .first)
                  .decoration! as BoxDecoration)
              .border! as Border)
          .top
          .color;

  group('our own widgets', () {
    for (final (tone, raw, text) in [
      (ControlTone.good, AppSemantics.good, _text.good),
      (ControlTone.warn, AppSemantics.warn, _text.warn),
      (ControlTone.locked, AppSemantics.danger, _text.danger),
    ]) {
      testWidgets('status badge, ${tone.name}', (tester) async {
        await pump(
            tester,
            (_) => StatusBadge(
                icon: Icons.circle, label: 'mode', value: 'value', tone: tone));
        expect(drawn(tester, find.text('value')), text);
        expect(icon(tester, Icons.circle), raw);
        expect(frame(tester, find.text('value')), raw);
      });
    }

    testWidgets('advisory note: a warning is amber, an explanation grey',
        (tester) async {
      await pump(
          tester,
          (_) => const Column(children: [
                AdvisoryNote(text: 'warning'),
                AdvisoryNote.info(text: 'why'),
              ]));
      expect(drawn(tester, find.text('warning')), _text.warn);
      expect(icon(tester, Icons.warning_amber_rounded), AppSemantics.warn);
      expect(drawn(tester, find.text('why')), AppPalette.light.muted);
      expect(icon(tester, Icons.info_outline), AppPalette.light.muted);
    });

    testWidgets('a button\'s icon shares its label\'s colour, its frame does '
        'not', (tester) async {
      await pump(
          tester,
          (_) => ControlButton(
              variant: ControlButtonVariant.warn,
              icon: Icons.bolt,
              label: 'restore',
              onPressed: () {}));
      expect(drawn(tester, find.text('restore')), _text.danger);
      expect(icon(tester, Icons.bolt), _text.danger);
      expect(frame(tester, find.text('restore')), AppSemantics.danger);
    });

    testWidgets('settings link', (tester) async {
      await pump(
          tester,
          (_) => SettingsLinkRow(
              icon: Icons.link, label: 'link', onTap: () {}));
      expect(drawn(tester, find.text('link')), _text.accentSecondary);
      expect(icon(tester, Icons.link), _teal.accentSecondary);
    });

    testWidgets('direction: word darker, arrow and frame not', (tester) async {
      await pump(
          tester,
          (c) => Column(children: [
                PvltNumeric.percent(
                  percent: 50,
                  caption: 'soc',
                  subText: 'supplying',
                  subIcon: powerFlowIcon(PowerFlow.discharging),
                  subColor: powerFlowColor(c, PowerFlow.discharging),
                  subTextColor: powerFlowTextColor(c, PowerFlow.discharging),
                ),
                ReadoutBadgePill(
                  text: 'charging',
                  accent: powerFlowColor(c, PowerFlow.charging),
                  textColor: powerFlowTextColor(c, PowerFlow.charging),
                ),
              ]));
      expect(drawn(tester, find.text('supplying')), _text.warn);
      expect(icon(tester, powerFlowIcon(PowerFlow.discharging)),
          AppSemantics.warn);
      expect(drawn(tester, find.text('charging')), _text.good);
      expect(frame(tester, find.text('charging')), AppSemantics.good);
    });
  });

  group('charts', () {
    testWidgets('live chart: each track writes in the text version of its line',
        (tester) async {
      final trend = LiveTrendBuffer();
      late List<TrendTrack> tracks;
      await pump(tester, (c) {
        tracks = [
          for (final (modules, bank) in [
            (DisplayModules.battery, false),
            (DisplayModules.capacitor, false),
            (DisplayModules.powerBank, true),
          ])
            ...chartTracksFor(c,
                modules: modules,
                isPowerBank: bank,
                tele: StaticCardTelemetry(
                    sample: TelemetrySample(
                        timestamp: DateTime(2026, 12, 24),
                        pvlt: 13.2,
                        svlt: 5,
                        current: -1.5),
                    trend: trend,
                    tempUnit: TempUnit.celsius)),
        ];
        return TrendTrackHeader(track: tracks.first, buffer: trend);
      });
      final textOf = {
        _teal.accent: _text.accent,
        _teal.accentSecondary: _text.accentSecondary,
        AppSemantics.good: _text.good,
      };
      expect({for (final t in tracks) t.color}, textOf.keys.toSet());
      for (final t in tracks) {
        expect(t.textColor, textOf[t.color], reason: t.label);
      }
      expect(drawn(tester, find.text('--')), tracks.first.textColor);
    });

    HistoryTrendPainter painter({
      HistoryChartSeries series = HistoryChartSeries.voltage,
      Color vText = const Color(0xFF0000FF),
      Color tText = const Color(0xFFFF00FF),
    }) =>
        HistoryTrendPainter(
          buckets: [
            for (var i = 0; i < 4; i++)
              // Narrow bands: a wide one is painted over the direction word
              // and changes its colour.
              HistoryBucket(
                  at: DateTime(2026, 12, 24, 9, i),
                  avgPvlt: 13.0 + i / 10,
                  minPvlt: 12.99 + i / 10,
                  maxPvlt: 13.01 + i / 10,
                  avgTemp: 25.0 + i,
                  minTemp: 24,
                  maxTemp: 30,
                  avgAmpere: i - 1.5,
                  minAmpere: i - 1.6,
                  maxAmpere: i - 1.4,
                  count: 60),
          ],
          tempUnit: TempUnit.celsius,
          hasTemp: true,
          multiDay: false,
          bucketMs: 60000,
          selected: 1,
          series: series,
          currentDirectionLabel: '+ in',
          vColor: const Color(0xFFFF0000),
          tColor: const Color(0xFF00FF00),
          vText: vText,
          tText: tText,
          grid: const Color(0xFF333333),
          text: const Color(0xFF888888),
        );

    for (final series in [HistoryChartSeries.voltage, HistoryChartSeries.both]) {
      testWidgets('history chart, ${series.name}: numbers in the text colours, '
          'lines and markers not', (tester) async {
        // The test font draws solid boxes, so a number is a block of exactly
        // its own colour.
        const size = Size(320, 160);
        final pixels = (await tester.runAsync(() async {
          final rec = ui.PictureRecorder();
          painter(series: series).paint(Canvas(rec), size);
          final image = await rec.endRecording().toImage(320, 160);
          return (await image.toByteData())!;
        }))!;
        Set<int> seen(int from, int to) => {
              for (var y = 0; y < 160; y++)
                for (var x = from; x < to; x++)
                  pixels.getUint32((y * 320 + x) * 4) >> 8,
            };
        const v = 0xFF0000, t = 0x00FF00, vText = 0x0000FF, tText = 0xFF00FF;
        final left = seen(0, HistoryChartGeometry.left.toInt() - 5);
        final right = seen(320 - 35, 320);
        expect(left, contains(vText));
        expect(left, isNot(contains(v)));
        expect(right, contains(tText));
        expect(right, isNot(contains(t)));
        // In the plot: the markers (filled discs), the latest value, and in
        // [HistoryChartSeries.both] the direction word by the zero line.
        expect(
            seen(45, 275),
            containsAll([
              v,
              t,
              vText,
              if (series == HistoryChartSeries.both) tText,
            ]));
      });
    }

    test('history chart: a change of colour alone repaints', () {
      expect(painter().shouldRepaint(painter()), isFalse);
      expect(painter().shouldRepaint(painter(vText: Colors.black)), isTrue);
      expect(painter().shouldRepaint(painter(tText: Colors.black)), isTrue);
    });
  });

  group('Material defaults that would write in the raw accent', () {
    testWidgets('a text button with no colour of its own', (tester) async {
      await pump(
          tester,
          (_) => Column(children: [
                TextButton(onPressed: () {}, child: const Text('ok')),
                const TextButton(onPressed: null, child: Text('off')),
              ]));
      expect(drawn(tester, find.text('ok')), _text.accent);
      expect(drawn(tester, find.text('off')), isNot(_text.accent));
    });

    testWidgets('a selected list tile', (tester) async {
      await pump(
          tester,
          (_) => const ListTile(
              selected: true, leading: Icon(Icons.radio), title: Text('row')));
      expect(drawn(tester, find.text('row')), _text.accent);
    });

    testWidgets('a focused field\'s floating label', (tester) async {
      await pump(
          tester,
          (_) => const TextField(
              autofocus: true,
              decoration: InputDecoration(labelText: 'code')));
      await tester.pumpAndSettle();
      expect(drawn(tester, find.text('code')), _text.accent);
    });

    testWidgets('today in the calendar, unless it is the selected day',
        (tester) async {
      final today = DateTime(2026, 12, 24);
      Future<Color?> on(DateTime selected) async {
        await pump(
            tester,
            (_) => CalendarDatePicker(
                  key: ValueKey(selected),
                  initialDate: selected,
                  currentDate: today,
                  firstDate: DateTime(2026, 12),
                  lastDate: DateTime(2026, 12, 31),
                  onDateChanged: (_) {},
                ));
        await tester.pumpAndSettle();
        return drawn(tester, find.text('24'));
      }

      expect(await on(DateTime(2026, 12, 10)), _text.accent);
      expect(await on(today), _teal.onAccent);
    });

    for (final (name, theme, expected) in [
      ('light', AppTheme.light(accent: _teal), _teal.accent),
      ('dark', AppTheme.dark(accent: _teal), _teal.onAccent),
    ]) {
      testWidgets('a snack bar\'s button is visible, $name', (tester) async {
        await pump(
            tester,
            theme: theme,
            (c) => TextButton(
                  onPressed: () => ScaffoldMessenger.of(c).showSnackBar(SnackBar(
                      content: const Text('done'),
                      action: SnackBarAction(label: 'undo', onPressed: () {}))),
                  child: const Text('show'),
                ));
        await tester.tap(find.text('show'));
        await tester.pumpAndSettle();
        expect(drawn(tester, find.text('undo')), expected);
        final bar = tester
            .widget<Material>(find
                .descendant(
                    of: find.byType(SnackBar), matching: find.byType(Material))
                .first)
            .color!;
        final l = [expected.computeLuminance(), bar.computeLuminance()]..sort();
        expect((l[1] + 0.05) / (l[0] + 0.05), greaterThanOrEqualTo(4.5));
      });
    }
  });
}
