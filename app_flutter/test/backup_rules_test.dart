// Android system backup rules (design 0115).
//
// Google's cloud backup allows 25 MB per app. The day an app passes that, it
// stops being backed up — the whole app, not just the large file — and nobody
// is told. The database holds the history and the diagnostic log, so it passes
// that within hours of use. The rules therefore keep it out of the cloud.
//
// XML cannot refer to a Dart constant, so a renamed database file would leave
// these rules excluding a file that no longer exists: the backup would pick the
// new one up and stop working, with no error anywhere. That is what this file
// is for.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/data/app_database.dart';

const String _main = 'android/app/src/main';

/// XML with its comments removed, so the prose explaining a rule cannot be
/// mistaken for the rule.
String _xml(String path) => File('$_main/$path')
    .readAsStringSync()
    .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

/// Every `<exclude>` as `domain:path`, in file order.
List<String> _excludes(String xml) => [
      for (final m in RegExp(
        r'<exclude\s+domain="([^"]*)"\s+path="([^"]*)"\s*/>',
      ).allMatches(xml))
        '${m[1]}:${m[2]}',
    ];

void main() {
  /// The database and the three files SQLite may keep next to it. Android's
  /// default journal is `-journal`; the other two exist once WAL is on.
  const databaseFiles = <String>[
    'database:${Db.fileName}',
    'database:${Db.fileName}-journal',
    'database:${Db.fileName}-wal',
    'database:${Db.fileName}-shm',
  ];

  test('the manifest points at both rule files', () {
    final app = RegExp(r'<application\b[^>]*>')
        .firstMatch(_xml('AndroidManifest.xml'))![0]!;
    expect(app, contains('android:allowBackup="true"'));
    expect(app, contains('android:fullBackupContent="@xml/full_backup_content"'),
        reason: 'Android 7 to 11 reads only this one');
    expect(app,
        contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
        reason: 'Android 12 and later reads only this one');
  });

  test('Android 12+: the cloud never takes the database', () {
    final xml = _xml('res/xml/data_extraction_rules.xml');
    final cloud = RegExp(r'<cloud-backup\b[^>]*>(.*?)</cloud-backup>',
            dotAll: true)
        .firstMatch(xml);
    expect(cloud, isNotNull);
    expect(_excludes(cloud![1]!), databaseFiles);
  });

  test('Android 12+: a phone-to-phone transfer is not restricted', () {
    expect(_xml('res/xml/data_extraction_rules.xml'),
        isNot(contains('<device-transfer')),
        reason: 'no section means everything is carried; that transfer has no '
            '25 MB quota and is how the history reaches a new phone');
  });

  test('Android 7 to 11: the same files are excluded', () {
    expect(_excludes(_xml('res/xml/full_backup_content.xml')), databaseFiles);
  });

  test('neither file lists what to include', () {
    // The first <include> turns a rule file into "only what is listed", which
    // would silently drop the marker files, and any file added later.
    for (final f in ['data_extraction_rules', 'full_backup_content']) {
      expect(_xml('res/xml/$f.xml'), isNot(contains('<include')), reason: f);
    }
  });
}
