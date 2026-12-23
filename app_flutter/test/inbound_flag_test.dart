/// 2026-12-24 review, BLE-04 — the reassembler's main path requires the
/// inbound flag byte (byte[2] = 0x01), as `tools/fbparse.py` always has.
///
/// Before this, only the XOR (and, since FB-117 / 2026.11.26, the frame
/// boundary) decided whether a candidate was a frame, so a false sync — a
/// 0xB8 inside a payload, reached by the one-byte resync — was accepted
/// whenever its XOR happened to come out right.
///
/// Pinned here:
///   1. a checksum-correct candidate whose byte[2] is not 0x01 is returned as
///      not-a-frame (checksumOk false, its flag kept, as a bad XOR is) and the
///      stream resynchronises onto the real frame after it;
///   2. the field case: a stray 0xB8 in front of a real `0x20` frame reads as
///      `b8 b8 20 01 01 20`, which passes XOR and the boundary check; it used
///      to swallow the real frame (5 times in the field corpus, all this shape);
///   3. a real frame whose payload holds 0xB8 is still decoded;
///   4. the demo unit sends 0x01, so a demo link still decodes.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/demo/demo.dart';
import 'package:open_smart_batt/protocol/protocol.dart';

List<int> _frame(int selector, List<int> payload, {int flag = 0x01}) {
  final body = <int>[0xB8, selector, flag, payload.length, ...payload];
  return [...body, xorFold(body)];
}

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('a candidate whose byte[2] is not 0x01 is not a frame', () {
    for (final flag in [0x00, 0x02, 0x20, 0xFF]) {
      test('flag 0x${flag.toRadixString(16)}, XOR correct, then a real frame',
          () {
        final fake = _frame(Selectors.pvlt, const [0x05, 0x3C], flag: flag);
        final real = _frame(Selectors.twf, const [0x01]);
        expect(fake.sublist(1).contains(0xB8), isFalse,
            reason: 'the only sync after the fake is the real frame');
        final out = FrameReassembler().addBytes([...fake, ...real]);
        expect(out, hasLength(2));
        expect(out[0].checksumOk, isFalse);
        expect(out[0].flag, flag, reason: 'kept, so it can be told apart');
        expect(out[0].selector, Selectors.pvlt);
        expect(out[1].checksumOk, isTrue);
        expect(out[1].selector, Selectors.twf);
        expect(out[1].payload, [0x01]);
      });
    }

    test('the decoder does not see it', () {
      final d = TelemetryDecoder();
      for (final f in FrameReassembler().addBytes([
        ..._frame(Selectors.pvlt, const [0x05, 0x3C], flag: 0x00),
        ..._frame(Selectors.temperature, const [0x1E]),
      ])) {
        d.ingest(f);
      }
      expect(d.sample.pvlt, isNull);
      expect(d.sample.temperatureC, 30);
    });

    test('alone at the end of the buffer, too', () {
      final out = FrameReassembler()
          .addBytes(_frame(Selectors.current, const [0x01, 0xFC], flag: 0x00));
      expect(out.single.checksumOk, isFalse);
    });

    test('fragmented: the verdict waits for the whole candidate, as for XOR',
        () {
      final r = FrameReassembler();
      final fake = _frame(Selectors.pvlt, const [0x05, 0x3C], flag: 0x00);
      expect(r.addBytes(fake.sublist(0, 4)), isEmpty);
      final out = r.addBytes([...fake.sublist(4), ..._frame(0x20, [0x00])]);
      expect([for (final f in out) f.checksumOk], [false, true]);
    });
  });

  test('a stray 0xB8 before a real 0x20 frame no longer swallows it', () {
    // The real TWF frame `b8 20 01 01 20 b8` (its XOR is 0xB8). With one
    // more 0xB8 in front, the bytes from that one read as selector 0xB8,
    // flag 0x20, LEN 1, payload 01, XOR 20 — which checks out, and the
    // next byte is a 0xB8, so the boundary test passes too.
    final twf = _frame(Selectors.twf, const [0x20]);
    expect(_hex(twf), 'b8200101' '20b8');
    final pvlt = _frame(Selectors.pvlt, const [0x05, 0x3C]);
    final out = FrameReassembler().addBytes([0xB8, ...twf, ...pvlt]);
    final ok = [for (final f in out) if (f.checksumOk) f];
    expect([for (final f in ok) f.selector], [Selectors.twf, Selectors.pvlt]);
    expect(ok.first.payload, [0x20]);
    expect(out.first.checksumOk, isFalse);
    expect(out.first.flag, 0x20);
  });

  group('0xB8 inside a real payload', () {
    test('PVLT 14.64 V (05 b8) decodes, followed by a frame or not', () {
      final pvlt = _frame(Selectors.pvlt, const [0x05, 0xB8]);
      for (final bytes in [
        pvlt,
        [...pvlt, ..._frame(Selectors.twf, const [0x00])],
      ]) {
        final d = TelemetryDecoder();
        for (final f in FrameReassembler().addBytes(bytes)) {
          d.ingest(f);
        }
        expect(d.sample.pvlt, 14.64, reason: _hex(bytes));
      }
    });

    test('0x24 with b8 b8 b7 b8 decodes', () {
      final out = FrameReassembler().addBytes([
        ..._frame(Selectors.dvol, const [0xB8, 0xB8, 0xB7, 0xB8]),
        ..._frame(Selectors.twf, const [0x00]),
      ]);
      expect([for (final f in out) f.checksumOk], [true, true]);
      expect(out.first.payload, [0xB8, 0xB8, 0xB7, 0xB8]);
    });
  });

  group('the demo unit', () {
    for (final kind in DemoKind.values) {
      test('${kind.id}: sends flag 0x01 and every frame decodes', () {
        final at = DateTime.utc(2026, 12, 24, 4);
        final unit = DemoPeripheral(kind, clock: () => at);
        final answer = [
          ...unit.answer(const CommandBuilder().extendedPoll()),
          ...unit.answer(const CommandBuilder().modeReadBack()),
        ];
        expect(answer, isNotEmpty);
        for (final a in answer) {
          expect(a[2], 0x01, reason: _hex(a));
        }
        final d = TelemetryDecoder();
        final frames =
            FrameReassembler().addBytes([for (final a in answer) ...a]);
        expect(frames, hasLength(answer.length));
        for (final f in frames) {
          expect(f.checksumOk, isTrue, reason: '$f');
          d.ingest(f, at: at);
        }
        expect(d.sample.pvlt, isNotNull);
        expect(d.sample.deviceType, kind.deviceType);
        expect(d.sample.mode, unit.statusByte);
      });
    }
  });
}
