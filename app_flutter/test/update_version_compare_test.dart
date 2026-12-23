// The version comparison behind the GitHub update check
// (UpdateService.checkForUpdate → _isNewer). It decides whether a side-loaded
// build is told to download another APK, and had no test before
// (2026-12-24 review, INFRA-10).
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/data/data.dart' show UpdateService;

void main() {
  // (latest release tag, running version, expected "tag is newer").
  const rows = <(String, String, bool)>[
    // Older vs newer, each segment, compared as numbers (not as text).
    ('v0.7.51', '0.7.50', true),
    ('v0.8.0', '0.7.99', true),
    ('v1.0.0', '0.99.99', true),
    ('v0.10.0', '0.9.9', true),
    ('v0.7.49', '0.7.50', false),
    ('v0.6.99', '0.7.0', false),
    // Equal versions are not an update, with or without the leading v.
    ('v0.7.50', '0.7.50', false),
    ('0.7.50', '0.7.50', false),
    // Release-candidate tags: the -rc suffix is ignored, the core decides.
    ('v0.7.51-rc.3', '0.7.50', true),
    ('v0.7.50-rc.26120168', '0.7.50', false),
    ('v0.7.50', '0.7.51-rc.2', false),
    // Missing segments count as 0.
    ('v1.0', '0.9.9', true),
    ('v1.0', '1.0.0', false),
    ('v1', '0.7.50', true),
    ('v0.7', '0.7.1', false),
    // Non-numeric parts count as 0, so a garbage tag never offers an update.
    ('vX.Y.Z', '0.7.50', false),
    ('v0.7.x', '0.7.50', false),
    ('', '0.7.50', false),
  ];

  for (final (tag, current, newer) in rows) {
    test('"$tag" is ${newer ? '' : 'not '}newer than "$current"', () {
      expect(UpdateService.isNewerForTesting(tag, current), newer);
    });
  }
}
