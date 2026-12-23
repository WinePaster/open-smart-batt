// The live chart repaints when what it draws changed, and only then
// (2026-12-24 review, DASH-05).
//
// The card is built inside the dashboard shell, which rebuilds on every
// `TelemetryController` notification, and `chartTracksFor` builds a fresh
// [TrendTrack] list on every one of those builds. `TrendTrack` has no value
// equality, so `shouldRepaint` used to compare two equal-valued tracks as
// different and repaint every plot on every parent rebuild, whether or not the
// buffer had moved.
//
//   P1 — `shouldRepaint` is false for an equal-valued fresh track and true for
//        each input `paint` reads.
//   P2 — a parent that rebuilds with fresh, equal tracks and an unchanged
//        buffer paints nothing; a new sample paints each plot once.
//   P3 — a repaint whose axis numbers read the same as last time lays none
//        of them out again (they used to be laid out on every paint and never
//        disposed).
//   P4 — reusing them changes no pixel, and every one the chart laid out is
//        disposed by the time it is gone.
//   P5 — under a disabled TickerMode (the device page's live tab while its
//        History tab is shown) the chart's clock stops: no rebuild however
//        many samples land. Shown again, it draws the newest data at once and
//        its clock runs again.
//
// Paints are counted through the source: [TrendTrackPainter.paint] asks the
// buffer for its range once per paint and nothing else in the chart does.
//
// CLEAN-ROOM: assertions derive from this project's own source and the review.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/live_trend_buffer.dart';
import 'package:open_smart_batt/theme/app_theme.dart';
import 'package:open_smart_batt/ui/dashboard/live_trend_chart.dart';

TelemetrySample _s(DateTime at, {double? pvlt, double? current}) =>
    TelemetrySample.empty()
        .copyWith(timestamp: at, pvlt: pvlt, current: current);

/// A [TrendSource] that counts the painter's one range query per paint.
class _CountingSource implements TrendSource {
  _CountingSource(this.inner);

  final LiveTrendBuffer inner;
  int rangeQueries = 0;

  @override
  int get revision => inner.revision;
  @override
  int get length => inner.length;
  @override
  double? get firstMs => inner.firstMs;
  @override
  double? get lastMs => inner.lastMs;
  @override
  double timeAt(int i) => inner.timeAt(i);
  @override
  double valueAt(TrendField field, int i) => inner.valueAt(field, i);
  @override
  bool hasData(TrendField field) => inner.hasData(field);
  @override
  ({double min, double max})? rangeOf(TrendField field) {
    rangeQueries++;
    return inner.rangeOf(field);
  }
}

/// What `chartTracksFor` does on every build: NEW instances, equal values.
/// Not `const` on purpose — a canonicalised const list would hide the defect.
List<TrendTrack> _freshTracks() => [
      TrendTrack(
        field: TrendField.current,
        label: 'Main current',
        unit: 'A',
        color: AppColors.cyan,
        spanZero: true,
        minSpan: 10,
        height: 92,
      ),
      TrendTrack(
        field: TrendField.pvlt,
        label: 'Voltage',
        unit: 'V',
        color: AppColors.cyan,
        decimals: 2,
        minSpan: 0.5,
      ),
    ];

/// The chart under a parent that rebuilds it, with fresh tracks, whenever
/// [rebuild] moves — the dashboard shell's shape.
Widget _host(TrendSource source, ValueNotifier<int> rebuild) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.dark(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ValueListenableBuilder<int>(
            valueListenable: rebuild,
            builder: (_, _, _) =>
                LiveTrendChart(buffer: source, tracks: _freshTracks()),
          ),
        ),
      ),
    );

void main() {
  final t0 = DateTime(2026, 12, 24, 10, 0, 0);

  LiveTrendBuffer seeded() {
    final b = LiveTrendBuffer(capacity: 900);
    for (var i = 0; i < 20; i++) {
      b.add(_s(t0.add(Duration(seconds: i)),
          pvlt: 13.2 + i * 0.01, current: -4.0 - i * 0.3));
    }
    return b;
  }

  group('P1 — shouldRepaint', () {
    final buffer = seeded();
    const grid = Color(0xFF2A3039);
    const axis = Color(0xFF838D9C);
    TrendTrack track({
      TrendField field = TrendField.pvlt,
      String label = 'Voltage',
      String unit = 'V',
      Color color = AppColors.cyan,
      int decimals = 2,
      bool spanZero = false,
      double height = 74,
      double minSpan = 0.5,
      String? directionKey,
    }) =>
        TrendTrack(
          field: field,
          label: label,
          unit: unit,
          color: color,
          decimals: decimals,
          spanZero: spanZero,
          height: height,
          minSpan: minSpan,
          directionKey: directionKey,
        );
    TrendTrackPainter painter({
      TrendSource? source,
      TrendTrack? t,
      int? revision,
      Color gridColor = grid,
      Color axisColor = axis,
    }) =>
        TrendTrackPainter(
          buffer: source ?? buffer,
          track: t ?? track(),
          revision: revision ?? buffer.revision,
          gridColor: gridColor,
          axisColor: axisColor,
        );

    test('a fresh, equal-valued track does not repaint', () {
      expect(painter().shouldRepaint(painter()), isFalse,
          reason: 'every parent rebuild builds a new TrendTrack');
    });

    test('fields the plot does not draw do not repaint', () {
      final old = painter();
      // The legend, the unit and the direction key are drawn by widgets
      // around the plot; the height reaches the plot as its size.
      expect(painter(t: track(label: 'Output')).shouldRepaint(old), isFalse);
      expect(painter(t: track(unit: 'mV')).shouldRepaint(old), isFalse);
      expect(painter(t: track(height: 92)).shouldRepaint(old), isFalse);
      expect(painter(t: track(directionKey: '+ / -')).shouldRepaint(old),
          isFalse);
    });

    test('each input the plot draws repaints', () {
      // The SAME track instance on both sides wherever the track is not the
      // input under test, so a track comparison cannot mask a missing one.
      final same = track();
      final old = painter(t: same);
      final changed = <String, TrendTrackPainter>{
        'revision': painter(t: same, revision: buffer.revision + 1),
        // A second source at the same revision: a frozen snapshot copies its
        // source's revision, and a new link's buffer counts from zero again.
        'source': painter(t: same, source: seeded()),
        'field': painter(t: track(field: TrendField.current)),
        'color': painter(t: track(color: AppSemantics.good)),
        'decimals': painter(t: track(decimals: 1)),
        'spanZero': painter(t: track(spanZero: true)),
        'minSpan': painter(t: track(minSpan: 1)),
        'gridColor': painter(t: same, gridColor: const Color(0xFFD4DAE3)),
        // A theme change moves the axis numbers' colour too.
        'axisColor': painter(t: same, axisColor: const Color(0xFF66707D)),
      };
      for (final MapEntry(:key, :value) in changed.entries) {
        expect(value.shouldRepaint(old), isTrue, reason: key);
      }
    });
  });

  testWidgets(
      'P2 — a parent rebuild with fresh tracks and no new sample paints '
      'nothing; a new sample paints each plot once', (t) async {
    final buffer = seeded();
    final source = _CountingSource(buffer);
    final rebuild = ValueNotifier(0);
    addTearDown(rebuild.dispose);

    await t.pumpWidget(_host(source, rebuild));
    await t.pump(const Duration(milliseconds: 120));
    expect(source.rangeQueries, 2, reason: 'the first frame paints both plots');

    source.rangeQueries = 0;
    for (var i = 0; i < 5; i++) {
      rebuild.value++;
      await t.pump(const Duration(milliseconds: 30));
    }
    expect(source.rangeQueries, 0,
        reason: 'five parent rebuilds, nothing new to draw');

    buffer.add(_s(t0.add(const Duration(seconds: 30)),
        pvlt: 13.5, current: -1));
    rebuild.value++;
    await t.pump(const Duration(milliseconds: 120));
    expect(source.rangeQueries, 2,
        reason: 'one new sample, one paint per plot');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'P3 — axis numbers that read the same are not laid out again',
      (t) async {
    final buffer = seeded();
    final source = _CountingSource(buffer);
    final rebuild = ValueNotifier(0);
    addTearDown(rebuild.dispose);
    TrendTrackPainter.debugLabelLayouts = 0;

    await t.pumpWidget(_host(source, rebuild));
    await t.pump(const Duration(milliseconds: 120));
    expect(TrendTrackPainter.debugLabelLayouts, 6,
        reason: 'first paint: three axis numbers on each of two plots');

    // Inside both ranges: every plot repaints, no axis number moves.
    TrendTrackPainter.debugLabelLayouts = 0;
    source.rangeQueries = 0;
    buffer.add(_s(t0.add(const Duration(seconds: 30)),
        pvlt: 13.25, current: -5.0));
    rebuild.value++;
    await t.pump(const Duration(milliseconds: 120));
    expect(source.rangeQueries, 2, reason: 'the new sample was painted');
    expect(TrendTrackPainter.debugLabelLayouts, 0,
        reason: 'the six axis numbers read exactly as before');

    // A voltage outside its range moves that plot's numbers, and only those.
    TrendTrackPainter.debugLabelLayouts = 0;
    buffer.add(_s(t0.add(const Duration(seconds: 31)),
        pvlt: 14.5, current: -5.0));
    rebuild.value++;
    await t.pump(const Duration(milliseconds: 120));
    expect(TrendTrackPainter.debugLabelLayouts, 3,
        reason: 'the voltage axis changed; the current axis did not');
    await t.pumpWidget(const SizedBox());
  });

  group('P4 — the kept axis numbers', () {
    Future<Uint8List> bytes(WidgetTester t, TrendTrackPainter p) async {
      const size = Size(400, 120);
      late Uint8List out;
      await t.runAsync(() async {
        final rec = ui.PictureRecorder();
        p.paint(Canvas(rec), size);
        final img = await rec
            .endRecording()
            .toImage(size.width.round(), size.height.round());
        out = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!
            .buffer
            .asUint8List();
        img.dispose();
      });
      return out;
    }

    testWidgets('paint the same pixels as numbers laid out afresh', (t) async {
      final buffer = seeded();
      final labels = TrendAxisLabels();
      addTearDown(labels.dispose);
      TrendTrackPainter painter({TrendAxisLabels? labels}) => TrendTrackPainter(
            buffer: buffer,
            track: _freshTracks().first,
            revision: buffer.revision,
            gridColor: const Color(0xFF2A3039),
            axisColor: const Color(0xFF838D9C),
            labels: labels,
          );
      final fresh = await bytes(t, painter());
      TrendTrackPainter.debugLabelLayouts = 0;
      final firstKept = await bytes(t, painter(labels: labels));
      final reused = await bytes(t, painter(labels: labels));
      expect(TrendTrackPainter.debugLabelLayouts, 3,
          reason: 'the second paint drew the three numbers it already had');
      expect(firstKept, fresh);
      expect(reused, fresh);
    });

    testWidgets('are all disposed once the chart is gone', (t) async {
      final created = <TextPainter>[];
      void onEvent(ObjectEvent e) {
        final o = e.object;
        if (e is! ObjectCreated || o is! TextPainter) return;
        final style = o.text?.style;
        // The axis numbers' style, and nothing else in this tree uses it.
        if (style?.fontSize == 10 &&
            (style?.fontFeatures?.contains(const FontFeature.tabularFigures()) ??
                false)) {
          created.add(o);
        }
      }

      FlutterMemoryAllocations.instance.addListener(onEvent);
      addTearDown(() => FlutterMemoryAllocations.instance.removeListener(onEvent));

      final buffer = seeded();
      final rebuild = ValueNotifier(0);
      addTearDown(rebuild.dispose);
      await t.pumpWidget(_host(buffer, rebuild));
      await t.pump(const Duration(milliseconds: 120));
      // Move the voltage axis twice, so some numbers are dropped mid-life.
      for (final v in [14.5, 15.5]) {
        buffer.add(_s(t0.add(const Duration(seconds: 40)), pvlt: v, current: -5));
        rebuild.value++;
        await t.pump(const Duration(milliseconds: 120));
      }
      expect(created.length, 12, reason: '6 at first, then 3 per move');
      final dropped = created.where((tp) => tp.debugDisposed).length;
      expect(dropped, 6,
          reason: 'the voltage numbers of the first two paints were dropped');

      await t.pumpWidget(const SizedBox());
      expect(created.where((tp) => !tp.debugDisposed), isEmpty);
    });
  });

  testWidgets('P5 — a hidden tab stops the clock; showing it catches up',
      (t) async {
    final buffer = seeded();
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    // ONE chart instance, built once: a parent rebuild does not rebuild it, so
    // whatever it draws after the tab comes back is its own doing.
    final chart = LiveTrendChart(buffer: buffer, tracks: _freshTracks());
    var chartBuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (identical(element.widget, chart)) chartBuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);

    // The device page's live tab: `Offstage` + `TickerMode`, same route.
    await t.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.dark(),
      home: Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (_, on, child) => Offstage(
            offstage: !on,
            child: TickerMode(enabled: on, child: child!),
          ),
          child: SingleChildScrollView(child: chart),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 120));
    Finder latest(String v) => find.text(v, skipOffstage: false);
    expect(latest('13.39 V'), findsOneWidget);

    shown.value = false;
    await t.pump();
    chartBuilds = 0;
    for (var i = 0; i < 5; i++) {
      buffer.add(_s(t0.add(Duration(seconds: 40 + i)),
          pvlt: 14.0 + i / 100, current: -5));
      await t.pump(const Duration(milliseconds: 120));
    }
    expect(chartBuilds, 0,
        reason: 'five samples behind a hidden tab, and nobody is looking');

    shown.value = true;
    await t.pump();
    expect(latest('14.04 V'), findsOneWidget,
        reason: 'the newest sample, on the first frame back');

    buffer.add(_s(t0.add(const Duration(seconds: 50)), pvlt: 14.2, current: -5));
    await t.pump(const Duration(milliseconds: 120));
    expect(latest('14.20 V'), findsOneWidget, reason: 'and the clock runs');
    await t.pumpWidget(const SizedBox());
  });
}
