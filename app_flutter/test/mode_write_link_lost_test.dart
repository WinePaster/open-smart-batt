/// FB 2026.09.27/003 — a link dropped while watching `0x23` after a mode write
/// must never read as "changed". The disconnect clears the live sample, so the
/// mode goes 2 → null; the old `mode != before` check turned that into
/// 「復電完成 —— 裝置現在回報：--」 for a pack that was still cut off.
library;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/protocol/protocol.dart';
import 'package:open_smart_batt/ui/dashboard/status_controls_shared.dart';

/// Runs [watchModeAfterWrite] under a fake clock, with [script] giving the mode
/// the device reports at each 500 ms poll (the last value repeats).
ModeWatch _watch(int? before, List<int?> script,
    {Duration window = const Duration(seconds: 3), int? target}) {
  late ModeWatch result;
  var polls = 0;
  fakeAsync((fa) {
    watchModeAfterWrite(() {
      final v = script[polls < script.length ? polls : script.length - 1];
      polls++;
      return v;
    }, before, window, target: target)
        .then((r) => result = r);
    fa.elapse(window + const Duration(seconds: 1));
  });
  return result;
}

void main() {
  test('the 09.27/003 shape: cut off (2), then the link drops → linkLost', () {
    expect(_watch(2, [2, null]), ModeWatch.linkLost);
  });

  test('link drops on the very first poll → linkLost, not changed', () {
    expect(_watch(2, [null]), ModeWatch.linkLost);
  });

  test('a real move off the old mode → changed', () {
    expect(_watch(2, [2, 2, 0]), ModeWatch.changed);
  });

  test('device keeps reporting the old mode → unchanged', () {
    expect(_watch(2, [2]), ModeWatch.unchanged);
  });

  test('no reading before and none after → unchanged (nothing observed)', () {
    expect(_watch(null, [null]), ModeWatch.unchanged);
  });

  // 🔴 2026-12-24 review. This used to read 'no reading before, then a first
  // reading → changed (as before)': with nothing to compare against, ANY
  // reading counted as a change. But the first reading after a write is the
  // one our own `0x23` read-back provokes, so a pack that was still cut off
  // was reported as 「復電完成 —— 裝置現在回報：斷電」 and the plan stopped
  // retrying. With no reading before, only the state the write aims for is a
  // success; anything else is "unchanged" and the plan carries on.
  test('no reading before, then the TARGET reading → changed', () {
    expect(
        _watch(null, [null, 0], target: ReportedStatus.normal),
        ModeWatch.changed);
  });

  test('no reading before, then a non-target reading → unchanged', () {
    expect(
        _watch(null, [null, ReportedStatus.cutOffActive],
            target: ReportedStatus.normal),
        ModeWatch.unchanged);
  });

  test('no reading before, a non-target reading, then the target → changed',
      () {
    expect(
        _watch(null, [ReportedStatus.cutOffActive, ReportedStatus.normal],
            target: ReportedStatus.normal),
        ModeWatch.changed);
  });

  test('no reading before and no target → nothing can count as changed', () {
    expect(_watch(null, [null, 0]), ModeWatch.unchanged);
  });

  test('a known reading before is judged exactly as it was: any move counts',
      () {
    // Not the target (released, but to anti-theft) — still "changed", as
    // before the 2026-12-24 change; only the unknown-before rule moved.
    expect(
        _watch(ReportedStatus.cutOffActive, [ReportedStatus.antiTheftActive],
            target: ReportedStatus.normal),
        ModeWatch.changed);
  });

  test('the target each run-mode write aims for', () {
    expect(modeWriteTargetReading(ModeArg.unlock), ReportedStatus.normal);
    expect(modeWriteTargetReading(ModeArg.antiTheft),
        ReportedStatus.antiTheftActive);
    expect(modeWriteTargetReading(ModeArg.cutOff), ReportedStatus.cutOffActive);
    expect(modeWriteTargetReading(ModeArg.capacitorSelfCheck), isNull);
  });
}
