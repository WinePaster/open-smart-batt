// Dependency constraints that are rulings, not preferences.
//
// A version constraint is the one place a licence change can walk into this
// GPLv3 app without anything else noticing: a major upgrade still builds, every
// test still passes, and the new licence arrives with the lock file. So the
// constraints an owner ruled on are pinned here, where dropping one is a red
// test rather than a quiet diff in `pubspec.yaml`.
//
// Reads `pubspec.yaml` relative to the package root, which is the working
// directory `flutter test` runs in (same as `thanks_list_test.dart`). A plain
// line match, not a YAML parse: the `yaml` package is only a transitive
// dependency here, and the constraint is a single line by design.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final pubspec = File('pubspec.yaml').readAsStringSync();

  /// The constraint string for [package] under `dependencies:`, unquoted.
  String constraintOf(String package) {
    final m = RegExp('^  $package:[ \\t]*(.+)\$', multiLine: true)
        .firstMatch(pubspec);
    if (m == null) fail('no `$package:` line in pubspec.yaml');
    return m.group(1)!.trim().replaceAll(RegExp('^["\']|["\']\$'), '');
  }

  test('flutter_blue_plus stays below 2.0.0 (Owner ruling 2026-12-24, '
      'review Q6)', () {
    // 1.x is BSD-3-Clause; 2.0.0 moved to the "FlutterBluePlus License",
    // which asks for-profit users for a commercial licence. Crossing that line
    // needs an explicit owner ruling first — see the comment in pubspec.yaml.
    final c = constraintOf('flutter_blue_plus');
    expect(c, contains('<2.0.0'),
        reason: 'flutter_blue_plus must keep an explicit <2.0.0 upper bound; '
            'got "$c"');
    expect(c, isNot(startsWith('^')),
        reason: 'a caret hides the bound the ruling is about');
  });
}
