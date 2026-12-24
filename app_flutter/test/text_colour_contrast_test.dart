// design 0117 — every colour the app writes TEXT with reaches 4.5:1 on every
// background the app puts it on.
//
// ⚠️ Several of those backgrounds are a wash of the text's own colour, and two
// of the values sit exactly at 4.50 on theirs: raising a wash's alpha is enough
// to fail. So each wash below names the line of `lib/` it was read from, and a
// changed line fails here until the number is changed with it.
//
// What this cannot see: a colour used on a background that is not listed, and
// how any of it reads in sunlight or on a wide-gamut screen.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/theme/app_theme.dart';

const _minimum = 4.5; // WCAG 2.x AA for text below 18.66 px bold / 24 px

double _linear(double c) => c <= 0.04045
    ? c / 12.92
    : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _linear(c.r) + 0.7152 * _linear(c.g) + 0.0722 * _linear(c.b);

double contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// A same-coloured wash behind text: [colour] at [alpha] over the neutral
/// [under], as written in [file].
class _Wash {
  const _Wash(this.where, this.alpha, this.under, this.file, this.source);
  final String where;
  final double alpha;
  final Color Function(AppPalette) under;
  final String file;
  final String source;
}

Color _panel(AppPalette p) => p.panel;
Color _bg(AppPalette p) => p.bg;
Color _panel2(AppPalette p) => p.panel2;

const _badge = _Wash('device row badge', 0.09, _panel2,
    'ui/devices/devices_page_widgets.dart', 'color: color.withValues(alpha: 0.09)');
const _tag = _Wash('history row tag', 0.12, _panel2,
    'ui/history/history_row.dart', 'color: tone.withValues(alpha: 0.12)');
const _bluetoothOff = _Wash('Bluetooth-off notice', 0x12 / 255, _bg,
    'ui/devices/devices_page_widgets.dart',
    'color: AppSemantics.warn.withValues(alpha: 0x12 / 255)');
const _warnWashes = [
  _Wash('first-launch warning', 0.07, _panel,
      'ui/disclaimer/community_disclaimer.dart',
      'color: AppSemantics.warn.withValues(alpha: 0.07)'),
  _Wash('About warning', 0.07, _panel, 'ui/settings/settings_about_card.dart',
      'color: AppSemantics.warn.withValues(alpha: 0.07)'),
  _Wash('restore-power warning', 0.07, _panel,
      'ui/dashboard/release_cutoff_dialog.dart',
      'color: AppSemantics.warn.withValues(alpha: 0.07)'),
  _bluetoothOff,
  _badge,
  _Wash('held-speed badge', 0.14, _panel, 'ui/dashboard/speed_card.dart',
      'color: AppSemantics.warn.withValues(alpha: 0.14)'),
  _tag,
];
const _dangerWashes = [
  _badge,
  _Wash('collapsed alert row', 0.12, _bg, 'ui/alerts/alert_event_banner.dart',
      'color: AppSemantics.danger.withValues(alpha: 0.12)'),
];
const _pd = _Wash('PD badge', 0.18, _panel, 'ui/dashboard/power_path_row.dart',
    'fill: context.accent.accentSecondary.withValues(alpha: 0.18)');
const _unsaved = _Wash('unsaved-device notice', 0x12 / 255, _bg,
    'ui/devices/device_detail_page.dart',
    'color: AppSemantics.warn.withValues(alpha: 0x12 / 255)');

void main() {
  for (final (name, build, p) in [
    ('light', AppTheme.light, AppPalette.light),
    ('dark', AppTheme.dark, AppPalette.dark),
  ]) {
    group(name, () {
      void readable(String token, Color text, Color raw, List<_Wash> washes) {
        final grounds = {
          'panel': p.panel,
          'bg': p.bg,
          'panel2': p.panel2,
          for (final w in washes)
            w.where:
                Color.alphaBlend(raw.withValues(alpha: w.alpha), w.under(p)),
        };
        grounds.forEach((ground, color) => expect(
            contrast(text, color), greaterThanOrEqualTo(_minimum),
            reason: '$name: $token on $ground'));
      }

      test('status colours and grey', () {
        final t = build().extension<AppTextColors>()!;
        readable('warn', t.warn, AppSemantics.warn, _warnWashes);
        readable('good', t.good, AppSemantics.good, const [_badge]);
        readable('danger', t.danger, AppSemantics.danger, _dangerWashes);
        readable('event', t.event, AppSemantics.event, const [_tag]);
        readable('muted', p.muted, AppSemantics.warn, const [_unsaved]);
      });

      for (final a in AccentTheme.all) {
        test('the ${a.id} theme', () {
          final t = build(accent: a).extension<AppTextColors>()!;
          readable('accent', t.accent, a.accent, const []);
          readable('accentSecondary', t.accentSecondary, a.accentSecondary,
              const [_pd]);
        });
      }
    });
  }

  test('every wash above is the one in the source', () {
    for (final w in {..._warnWashes, ..._dangerWashes, _pd, _unsaved}) {
      expect(File('lib/${w.file}').readAsStringSync(), contains(w.source),
          reason: '${w.where}: update the alpha here too, and see that the '
              'text on it still passes');
    }
  });

  test('a light text colour has the hue of the colour it stands for', () {
    // Contrast alone would accept one theme's value pasted into another.
    double hue(Color c) => HSVColor.fromColor(c).hue;
    void sameHue(String name, Color text, Color raw) {
      final d = (hue(text) - hue(raw)).abs();
      expect(math.min(d, 360 - d), lessThan(6), reason: name);
    }

    for (final a in AccentTheme.all) {
      final t = AppTextColors.light(a);
      sameHue('${a.id} accent', t.accent, a.accent);
      sameHue('${a.id} accentSecondary', t.accentSecondary, a.accentSecondary);
    }
    final t = AppTextColors.light(AccentTheme.amber);
    sameHue('warn', t.warn, AppSemantics.warn);
    sameHue('good', t.good, AppSemantics.good);
    sameHue('danger', t.danger, AppSemantics.danger);
    sameHue('event', t.event, AppSemantics.event);
  });

  test('the dark theme writes with the original colours', () {
    for (final a in AccentTheme.all) {
      final t = AppTheme.dark(accent: a).extension<AppTextColors>()!;
      expect(t.warn, AppSemantics.warn);
      expect(t.good, AppSemantics.good);
      expect(t.danger, AppSemantics.danger);
      expect(t.event, AppSemantics.event);
      expect(t.accent, a.accent, reason: a.id);
      expect(t.accentSecondary, a.accentSecondary, reason: a.id);
    }
  });

  test('no text style in lib/ui is given a raw status or accent colour', () {
    // The rule of `text_colors.dart`, for the direct form. A colour that
    // reaches a text style through a variable is not seen here.
    final style = RegExp(
        r'(TextStyle|AppTextStyles\.\w+\(context\)\s*\.copyWith)\(');
    final raw = RegExp(r'AppSemantics\.(good|warn|danger|event)\b'
        r'|\baccent\.accent(Secondary)?\b'
        r'|colorScheme\.(error|primary|secondary)\b');
    final found = <String>[];
    var styles = 0;
    for (final f in Directory('lib/ui').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final s = f.readAsStringSync();
      for (final m in style.allMatches(s)) {
        styles++;
        var depth = 1, i = m.end;
        for (; depth > 0 && i < s.length; i++) {
          if (s[i] == '(') depth++;
          if (s[i] == ')') depth--;
        }
        final hit = raw.firstMatch(s.substring(m.end, i));
        if (hit != null) {
          final line = '\n'.allMatches(s.substring(0, m.start)).length + 1;
          found.add('${f.path}:$line ${hit[0]}');
        }
      }
    }
    expect(styles, greaterThan(300), reason: 'the scan found the styles');
    expect(found, isEmpty, reason: 'use context.textColors for text');
  });
}
