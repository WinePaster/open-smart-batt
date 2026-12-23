/// 2026-12-24 review, BLE-03 — a payload shorter than what its decode reads
/// leaves the sample as it was, instead of decoding the missing bytes as 0.
///
/// `InboundFrame.b()` returns 0 past the end of the payload. Before this, only
/// `0x24`, `0x47` and `0x3A` checked their length, so `0x2E` LEN 0 read
/// +512 A, `0x30` LEN 0 a VADJ of 0.00, `0x23` LEN 0 "normal", `0x10` LEN 0
/// another class, a short `0x26` a zero-filled serial.
///
/// Pinned here:
///   1. for every selector the decoder reads, every length below what it reads
///      (LEN 0 included) returns the prior sample itself — every field as it
///      was, on a prior state where "unchanged" and "zero" differ;
///   2. every payload length the field corpus holds for those selectors
///      decodes as it did before (`0x21` 1 and 2, `0x24` 4, `0x4B` 5, …);
///   3. `0x24` LEN 0 (a black box's) is still refused, and selectors the
///      decoder does not read (`0x34`, `0x41`, `0x25`, …) still pass through;
///   4. the table never asks for more than the shortest payload the corpus
///      holds — it must not start refusing frames real units send.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/models/telemetry_sample.dart';
import 'package:open_smart_batt/protocol/protocol.dart';

InboundFrame _frame(int selector, List<int> payload) {
  final body = <int>[0xB8, selector, 0x01, payload.length, ...payload];
  return FrameReassembler().addBytes([...body, xorFold(body)]).single;
}

final _t0 = DateTime.utc(2026, 12, 24, 1, 2, 3);
final _t1 = DateTime.utc(2026, 12, 24, 1, 2, 4);

/// A battery that has already reported everything, with no field at zero.
final TelemetrySample _pack = TelemetrySample.empty(_t0).copyWith(
  deviceType: 0x02,
  pvlt: 12.88,
  pvltGaugeIndex: 17,
  svlt: 12.5,
  temperatureC: 23,
  dvol: const [3.20, 3.21, 3.22, 3.23],
  dvolPending: false,
  vadj: 20.0,
  current: -3.0,
  warnOv: 16.0,
  warnUv: 11.5,
  warnOt: 80.0,
  warnOtByte: 0x14,
  dischargeV1: 1.5,
  dischargeV2: 2.5,
  capacityRaw: 77,
  sohBucket: 65,
  socPercent: 77,
  serial: '123456',
  dealerCode: '01680102',
  mac: 'AA:BB:CC:DD:EE:FF',
  mode: 0x01,
  twfRaw: 0x20,
  funcFlagsRaw: 0x5100,
);

/// The same, as a power bank, so the class-gated `0x49` / `0x4A` / `0x4B`
/// branches run.
final TelemetrySample _bank = _pack.copyWith(
  deviceType: 0x22,
  chargeCurrent: 0.5,
  designCapacityMah: 10000,
  portFlagsRaw: 0x06,
);

Map<String, Object?> _fields(TelemetrySample s) => {
      'timestamp': s.timestamp,
      'pvlt': s.pvlt,
      'pvltGaugeIndex': s.pvltGaugeIndex,
      'svlt': s.svlt,
      'temperatureC': s.temperatureC,
      'dvol': s.dvol?.toList(),
      'dvolPending': s.dvolPending,
      'vadj': s.vadj,
      'current': s.current,
      'warnOv': s.warnOv,
      'warnUv': s.warnUv,
      'warnOt': s.warnOt,
      'warnOtByte': s.warnOtByte,
      'dischargeV1': s.dischargeV1,
      'dischargeV2': s.dischargeV2,
      'chargeCurrent': s.chargeCurrent,
      'capacityRaw': s.capacityRaw,
      'designCapacityMah': s.designCapacityMah,
      'sohBucket': s.sohBucket,
      'socPercent': s.socPercent,
      'portFlagsRaw': s.portFlagsRaw,
      'deviceType': s.deviceType,
      'serial': s.serial,
      'dealerCode': s.dealerCode,
      'mac': s.mac,
      'mode': s.mode,
      'twfRaw': s.twfRaw,
      'funcFlagsRaw': s.funcFlagsRaw,
    };

/// What each decode reads, counted here from the formulas in
/// `telemetry_decoder.dart` (highest spec byte touched, from b4), not copied
/// from the production table — the last test compares the two.
const Map<int, int> _reads = {
  0x10: 1, // b4
  0x19: 2, // u16(4)
  0x20: 1, // b4
  0x21: 1, // b4 (a LEN 2 frame's second byte is not read)
  0x23: 1, // b4
  0x24: 4, // b4..b7
  0x26: 6, // b4..b9
  0x27: 4, // u16(4), b6, b7
  0x2B: 3, // b4, b5, b6 (b7 not kept)
  0x2E: 2, // u16(4)
  0x30: 2, // u16(4)
  0x37: 2, // u16(4)
  0x3A: 2, // u16(4)
  0x47: 8, // u16(4), u16(6), u16(8), u16(10)
  0x49: 4, // u16(6)
  0x4A: 4, // u16(4), u16(6)
  0x4B: 4, // u16(4), b6, b7
  0x96: 3, // b6
};

/// Shortest payload per selector in the field corpus (all LENs seen, about
/// 220 million frames, 2026-12-24; the table is kept with the project's
/// internal notes). `0x96` has never been seen on the wire.
const Map<int, int> _corpusShortest = {
  0x10: 1,
  0x19: 2,
  0x20: 1,
  0x21: 1,
  0x23: 1,
  0x24: 0,
  0x26: 6,
  0x27: 6,
  0x2B: 4,
  0x2E: 2,
  0x30: 2,
  0x37: 2,
  0x3A: 2,
  0x47: 8,
  0x49: 4,
  0x4A: 4,
  0x4B: 5,
};

/// Non-zero filler, so a zero-padded decode cannot look like the prior state.
List<int> _filler(int n) => [for (var i = 0; i < n; i++) 0x05 + i];

void main() {
  group('a payload shorter than its decode reads changes nothing', () {
    for (final e in _reads.entries) {
      final sel = e.key;
      for (var len = 0; len < e.value; len++) {
        for (final (name, base) in [('battery', _pack), ('power bank', _bank)]) {
          test('0x${sel.toRadixString(16)} LEN $len on a $name', () {
            final out =
                TelemetryDecoder.apply(base, _frame(sel, _filler(len)), at: _t1);
            expect(_fields(out), _fields(base));
            expect(identical(out, base), isTrue,
                reason: 'a refused frame returns the prior sample itself');
          });
        }
      }
    }

    test('through the accumulator too: nothing changes, nothing is emitted', () {
      final d = TelemetryDecoder(initial: _pack);
      final before = d.sample;
      for (final sel in [0x2E, 0x30, 0x23, 0x10, 0x26]) {
        expect(identical(d.ingest(_frame(sel, const []), at: _t1), before),
            isTrue,
            reason: '0x${sel.toRadixString(16)} LEN 0');
      }
      expect(d.sample.current, -3.0, reason: 'not +512 A');
      expect(d.sample.vadj, 20.0, reason: 'not 0.00');
      expect(d.sample.mode, 0x01, reason: 'not "normal"');
      expect(d.sample.deviceType, 0x02, reason: 'class not flipped');
      expect(d.sample.serial, '123456', reason: 'serial not zero-filled');
    });
  });

  group('every payload length the corpus holds decodes as before', () {
    TelemetrySample on(TelemetrySample base, int sel, List<int> p) =>
        TelemetryDecoder.apply(base, _frame(sel, p), at: _t1);

    test('0x10 LEN 1', () => expect(on(_pack, 0x10, [0x17]).deviceType, 0x17));
    test('0x19 LEN 2', () => expect(on(_pack, 0x19, [0x05, 0x3C]).pvlt, 13.40));
    test('0x20 LEN 1', () => expect(on(_pack, 0x20, [0x01]).twfRaw, 0x01));
    test('0x21 LEN 1 and LEN 2', () {
      expect(on(_pack, 0x21, [0x1E]).temperatureC, 30);
      expect(on(_pack, 0x21, [0x1E, 0xE2]).temperatureC, 30);
    });
    test('0x23 LEN 1', () => expect(on(_pack, 0x23, [0x00]).mode, 0x00));
    test('0x24 LEN 4, and LEN 0 still refused', () {
      final cells = on(_pack, 0x24, [0xA0, 0xA1, 0xA2, 0xA3]).dvol!;
      expect(cells[0], closeTo(3.20, 1e-9));
      expect(cells[3], closeTo(3.26, 1e-9));
      expect(identical(on(_pack, 0x24, const []), _pack), isTrue);
    });
    test('0x26 LEN 6', () {
      expect(on(_pack, 0x26, [0, 0, 0, 0, 0x30, 0x39]).serial, '012345');
    });
    test('0x27 LEN 6', () {
      expect(on(_pack, 0x27, [0x00, 0xA8, 0x02, 0x17, 0x00, 0x00]).dealerCode,
          '01680217');
    });
    test('0x2B LEN 4', () {
      final s = on(_pack, 0x2B, [0x40, 0x2C, 0x28, 0x14]);
      expect(s.warnOv, closeTo(16.0, 1e-9));
      expect(s.warnUv, closeTo(11.5, 1e-9));
      expect(s.warnOtByte, 0x28);
    });
    test('0x2E LEN 2', () => expect(on(_pack, 0x2E, [0x01, 0xFC]).current, 4.0));
    test('0x30 LEN 2', () => expect(on(_pack, 0x30, [0x07, 0xE4]).vadj, 20.20));
    test('0x37 LEN 2', () => expect(on(_pack, 0x37, [0x04, 0xEC]).svlt, 12.60));
    test('0x3A LEN 2', () {
      expect(on(_pack, 0x3A, [0x58, 0x00]).funcFlagsRaw, 0x5800);
    });
    test('0x47 LEN 8', () {
      final s = on(_pack, 0x47, [0x0C, 0x80, 0x0C, 0x81, 0x0C, 0x82, 0x0C, 0x83]);
      expect(s.dvol, [3.2, 3.201, 3.202, 3.203]);
    });
    test('0x49 LEN 4 (power bank)', () {
      expect(on(_bank, 0x49, [0x0F, 0xA0, 0x03, 0xE8]).chargeCurrent, 1.0);
    });
    test('0x4A LEN 4, power bank and battery', () {
      expect(on(_bank, 0x4A, [0x0F, 0xA0, 0x03, 0xE8]).current,
          closeTo(0.5 - 1.0, 1e-9));
      final p = on(_pack, 0x4A, [0x03, 0xE8, 0x07, 0xD0]);
      expect(p.dischargeV1, closeTo(1.0, 1e-9));
      expect(p.dischargeV2, closeTo(2.0, 1e-9));
    });
    test('0x4B LEN 5 (power bank)', () {
      final s = on(_bank, 0x4B, [0x27, 0x10, 0x3C, 0x02, 0x00]);
      expect(s.designCapacityMah, 10000);
      expect(s.socPercent, 60);
      expect(s.portFlagsRaw, 0x02);
    });
    test('0x96 LEN 3 (never seen on the wire; decoded as it always was)', () {
      expect(on(_pack, 0x96, [0x00, 0x00, 0x32]).socPercent, 50);
    });

    test('selectors the decoder does not read still pass through', () {
      for (final (sel, p) in [
        (0x34, _filler(10)),
        (0x34, _filler(11)),
        (0x41, _filler(6)),
        (0x41, _filler(8)),
        (0x25, const <int>[]),
        (0x2F, const <int>[]),
        (0x3B, const <int>[]),
      ]) {
        expect(identical(on(_pack, sel, p), _pack), isTrue,
            reason: '0x${sel.toRadixString(16)} LEN ${p.length}');
      }
    });
  });

  group('the length table', () {
    test('is what each decode reads', () {
      expect(TelemetryDecoder.payloadBytesRead, _reads);
    });

    test('never asks for more than the shortest payload the corpus holds', () {
      for (final e in TelemetryDecoder.payloadBytesRead.entries) {
        final shortest = _corpusShortest[e.key];
        if (shortest == null) continue; // 0x96: never on the wire
        // 0x24 LEN 0 is the black box's, refused since design 0108.
        if (e.key == 0x24) continue;
        expect(e.value, lessThanOrEqualTo(shortest),
            reason: '0x${e.key.toRadixString(16)}');
      }
    });
  });
}
