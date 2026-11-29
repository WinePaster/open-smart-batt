/// TWF (selector `0x20`): the ONE bit the app reads.
///
/// Everything else about this byte is recorded and never interpreted — see
/// `test/twf_no_fault_claim_test.dart` for why (the old 「fault」 reading turned
/// out to mean "charging" on a power bank). Bit1 is the exception, and it is a
/// narrow one: it is the pack's OWN under-voltage protection, reported by the
/// pack, not a fault we infer (protocol/twf-status.md; design 0111).
///
/// Why the app reads the bit and does not compute it from voltage: the pack
/// sets it per CELL, and it clears higher than it sets. A pack can read a
/// perfectly ordinary 12.2 V on the rail while protecting itself — exactly the
/// field report that started this (「低壓保護好像不會顯示」) — and the same cell
/// voltage can mean "on" or "off" depending on which way it was travelling.
library;

import 'product_class.dart';

/// TWF bit1 — the pack's under-voltage protection is active.
const int twfUnderVoltageBit = 0x02;

/// True while [twf] reports the pack's own low-voltage protection AND the
/// class is one the bit is read for.
///
/// * A bit test, not `== 0x02`: bit1 is its own flag; bit0 (`0x01`) is a
///   different one and must not trigger this.
/// * Batteries and black boxes only. A power bank's TWF means something else
///   entirely (`0x20` = charging), and capacitors / unclassified units have no
///   evidence for this bit. Black boxes are included by owner ruling
///   (2026-11-29) with no field sample of the bit set on one yet.
/// * Null (no TWF frame yet) is false — the app shows this only while it is
///   positively reported, and never claims the opposite.
bool lowVoltageProtectionActive(ProductClass cls, int? twf) =>
    twf != null &&
    (cls == ProductClass.smartBattery || cls == ProductClass.blackBox) &&
    (twf & twfUnderVoltageBit) != 0;
