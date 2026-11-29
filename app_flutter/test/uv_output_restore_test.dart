/// design 0111 §9 — 復電 pressed while the pack's low-voltage protection has
/// cut the output. `0x23` already reads normal (`00`) and will not move, so the
/// success check watches the output rail (SVLT) instead.
library;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';

/// [script][0] is the reading at the moment of the write; the rest are the
/// 500 ms polls (last value repeats).
ModeWatch _watch(List<double?> script) {
  late ModeWatch result;
  var reads = 0;
  fakeAsync((fa) {
    watchOutputRestored(() {
      final v = script[reads < script.length ? reads : script.length - 1];
      reads++;
      return v;
    }, const Duration(seconds: 3))
        .then((r) => result = r);
    fa.elapse(const Duration(seconds: 4));
  });
  return result;
}

void main() {
  group('watchOutputRestored', () {
    test('rail comes back (2026.11.29/003: 0 → 12.19 V) → changed', () {
      expect(_watch([0.0, 0.0, 0.0, 12.19]), ModeWatch.changed);
    });
    test('rail stays at 0 V → unchanged', () {
      expect(_watch([0.0]), ModeWatch.unchanged);
    });
    test('link drops mid-watch → linkLost, never changed', () {
      expect(_watch([0.0, 0.0, null]), ModeWatch.linkLost);
    });
  });

  group('outputCutByLowVoltageProtection', () {
    const b = ProductClass.smartBattery;
    test('the field episode: bit1, rail 0 V, pack 12.2 V → cut', () {
      expect(
          outputCutByLowVoltageProtection(b, twf: 0x02, pvlt: 12.2, svlt: 0.0),
          isTrue);
    });
    test('bit1 with the rail ON (1198, 2026-08-23) → not cut', () {
      expect(
          outputCutByLowVoltageProtection(b,
              twf: 0x02, pvlt: 12.2, svlt: 12.19),
          isFalse);
    });
    test('rail 0 V without bit1 → not this', () {
      expect(
          outputCutByLowVoltageProtection(b, twf: 0x00, pvlt: 12.2, svlt: 0.0),
          isFalse);
    });
    test('all-zero burst (pack side 0 V too) → not cut', () {
      expect(
          outputCutByLowVoltageProtection(b, twf: 0x02, pvlt: 0.0, svlt: 0.0),
          isFalse);
    });
    test('black box counts, power bank does not', () {
      expect(
          outputCutByLowVoltageProtection(ProductClass.blackBox,
              twf: 0x02, pvlt: 12.2, svlt: 0.0),
          isTrue);
      expect(
          outputCutByLowVoltageProtection(ProductClass.powerBank,
              twf: 0x02, pvlt: 12.2, svlt: 0.0),
          isFalse);
    });
    test('no readings yet → not cut', () {
      expect(
          outputCutByLowVoltageProtection(b, twf: 0x02, pvlt: null, svlt: null),
          isFalse);
    });
  });
}
