// design 0111: TWF bit1 = the pack's own low-voltage protection, read for
// batteries and black boxes only.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/models/models.dart';

void main() {
  group('lowVoltageProtectionActive', () {
    for (final cls in [ProductClass.smartBattery, ProductClass.blackBox]) {
      test('$cls: bit1 set ⇒ active', () {
        expect(lowVoltageProtectionActive(cls, 0x02), isTrue);
        expect(lowVoltageProtectionActive(cls, 0x03), isTrue);
      });
      test('$cls: bit1 clear or no frame ⇒ not active', () {
        for (final v in <int?>[null, 0x00, 0x01, 0x20, 0x21]) {
          expect(lowVoltageProtectionActive(cls, v), isFalse, reason: '$v');
        }
      });
    }
    test('every other class ignores the bit', () {
      for (final cls in ProductClass.values) {
        if (cls == ProductClass.smartBattery || cls == ProductClass.blackBox) {
          continue;
        }
        expect(lowVoltageProtectionActive(cls, 0x02), isFalse,
            reason: '$cls');
      }
    });
  });
}
