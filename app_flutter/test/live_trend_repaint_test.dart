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
//
// Paints are counted through the source: [TrendTrackPainter.paint] asks the
// buffer for its range once per paint and nothing else in the chart does.
//
// CLEAN-ROOM: assertions derive from this project's own source and the review.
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

    await t.pumpWidget(MaterialApp(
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
    ));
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
}
