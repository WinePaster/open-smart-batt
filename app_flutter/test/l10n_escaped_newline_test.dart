// An `.arb` value that writes a line break as `\\n` (an escaped backslash
// followed by `n`) is valid JSON, generates, analyzes and runs, and then
// prints a literal backslash-n to the user. The release confirmation dialog
// shipped that way in both locales (2026-12-24 review, UXV-02).
//
// Two layers are checked:
//   * the generated getters the app actually calls (what the user sees);
//   * every message value of both `.arb` files (so the next string written
//     this way goes red before it reaches a dialog).
//
// The `.arb` files are only READ here; they are never rewritten.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:open_smart_batt/l10n/app_localizations_en.dart';
import 'package:open_smart_batt/l10n/app_localizations_zh.dart';

void main() {
  group('releaseConfirmBody', () {
    for (final entry in {
      'en': AppLocalizationsEn().releaseConfirmBody,
      'zh': AppLocalizationsZh().releaseConfirmBody,
    }.entries) {
      test('${entry.key}: paragraphs are split by a real newline', () {
        final body = entry.value;
        expect(body.contains('\n\n'), isTrue,
            reason: 'expected a blank line between the two paragraphs: '
                '${jsonEncode(body)}');
        expect(body.contains(r'\'), isFalse,
            reason: 'a literal backslash reaches the dialog: '
                '${jsonEncode(body)}');
      });
    }

    test('zh addresses the user as 你, not 您', () {
      final body = AppLocalizationsZh().releaseConfirmBody;
      expect(body.contains('您'), isFalse, reason: body);
      expect(body.contains('你的電池'), isTrue, reason: body);
    });
  });

  test('no message in either .arb carries a literal backslash-n', () {
    const arbs = ['lib/l10n/app_en.arb', 'lib/l10n/app_zh.arb'];
    final offenders = <String>[];
    for (final f in arbs) {
      final raw = jsonDecode(File(f).readAsStringSync()) as Map;
      raw.forEach((k, v) {
        if ((k as String).startsWith('@') || v is! String) return;
        // After JSON decoding, a real newline is one character; the mistake
        // is the two characters `\` `n`.
        if (v.contains(r'\n')) offenders.add('$f :: $k = ${jsonEncode(v)}');
      });
    }
    expect(offenders, isEmpty,
        reason: 'an .arb value spells a line break as `\\\\n`; write `\\n` '
            'so gen-l10n emits a real newline');
  });
}
