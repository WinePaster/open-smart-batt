// The wait between pressing 連線 and the link being usable (FB-92, design 0075),
// tested on its own.
//
// `devices_page_test.dart` covers what the page does with the answer, driven by
// taps. The rules that decide the answer — which condition is asked first, when
// "nothing is running" means over and when it means not started, and what
// happens at twenty seconds — are timing and ordering, which a widget test
// cannot schedule. Extracting them (design 0118 D2) is what lets this file
// exist.
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/state/ready_waiter.dart';
import 'package:open_smart_batt/state/state.dart';

const _unit = 'AA:BB:CC:DD:EE:01';
const _other = 'AA:BB:CC:DD:EE:02';

/// The seven answers a wait reads, settable one at a time.
class _Conn extends ChangeNotifier implements ConnectionController {
  String? errorFor;
  bool stalled = false;
  bool online = false;
  bool busy = false;
  bool retrying = false;
  bool armed = false;

  @override
  String? connectedDeviceId = _unit;

  @override
  String? lastErrorFor(String? id) => id == errorFor ? 'wrong_device' : null;
  @override
  bool isSetupStalledFor(String? id) => stalled && id == _unit;
  @override
  bool get isOnline => online;
  @override
  bool get isBusy => busy;
  @override
  bool get isRetrying => retrying;
  @override
  bool get isAutoConnectArmed => armed;

  /// One controller notification after [change].
  void say(void Function() change) {
    change();
    notifyListeners();
  }

  bool get heard => hasListeners;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late _Conn conn;
  late ReadyWaiter waiter;

  setUp(() {
    conn = _Conn();
    waiter = ReadyWaiter(conn);
  });

  /// Runs [body] on a fake clock with a wait for [_unit] already started, and
  /// hands it a reader for how that wait ended (null while it is running).
  void waiting(
    void Function(FakeAsync clock, ReadyOutcome? Function() ended) body, {
    void Function()? before,
  }) {
    fakeAsync((clock) {
      before?.call();
      ReadyOutcome? got;
      waiter.wait(_unit).then((o) => got = o);
      body(clock, () {
        clock.flushMicrotasks();
        return got;
      });
      waiter.dispose();
      expect(clock.pendingTimers, isEmpty, reason: 'a wait left its timer');
    });
  }

  group('how a wait ends', () {
    test('the link is up and it is this unit', () {
      waiting((clock, ended) {
        conn.say(() => conn.busy = true);
        expect(ended(), isNull);
        conn.say(() => conn.online = true);
        expect(ended(), ReadyOutcome.ready);
      });
    });

    test('🔴 a failure is asked before success', () {
      // `wrong_device` is filed while a link is UP: the app connected and the
      // unit turned out to be a different one. Asking "is it online" first
      // would open a page on the wrong unit.
      waiting((clock, ended) {
        conn.say(() {
          conn.online = true;
          conn.errorFor = _unit;
        });
        expect(ended(), ReadyOutcome.failed);
      });
    });

    test('an error about another unit is not an answer', () {
      waiting((clock, ended) {
        conn.say(() {
          conn.busy = true;
          conn.errorFor = _other;
        });
        expect(ended(), isNull);
      });
    });

    test('three silent connections', () {
      waiting((clock, ended) {
        conn.say(() {
          conn.busy = true;
          conn.stalled = true;
        });
        expect(ended(), ReadyOutcome.stalled);
      });
    });

    test('🔴 a link that is up for ANOTHER unit is not success', () {
      waiting((clock, ended) {
        conn.say(() {
          conn.online = true;
          conn.connectedDeviceId = _other;
        });
        expect(ended(), ReadyOutcome.abandoned);
      });
    });

    test('it was already over when the wait was asked for', () {
      // No notification will follow, so a wait that only listened would hang.
      waiting(
        before: () => conn.online = true,
        (clock, ended) => expect(ended(), ReadyOutcome.ready),
      );
    });
  });

  group('nothing is running', () {
    test('🔴 at the start it means "not yet", not "over"', () {
      waiting((clock, ended) {
        conn.say(() {});
        conn.say(() {});
        expect(ended(), isNull,
            reason: 'connect() returns before `connecting` is delivered');
        conn.say(() => conn.busy = true);
        conn.say(() => conn.online = true);
        expect(ended(), ReadyOutcome.ready);
      });
    });

    test('🔴 after work was seen it means "over"', () {
      // Auto-reconnect off, and the link dropped before `ready`: no error is
      // filed and nothing retries, so nothing else would ever end this.
      waiting((clock, ended) {
        conn.say(() => conn.busy = true);
        conn.say(() => conn.busy = false);
        expect(ended(), ReadyOutcome.abandoned);
      });
    });

    test('an armed retry, or a hand-off to the system, is still work', () {
      waiting((clock, ended) {
        conn.say(() => conn.busy = true);
        conn.say(() {
          conn.busy = false;
          conn.retrying = true;
        });
        expect(ended(), isNull);
        conn.say(() {
          conn.retrying = false;
          conn.armed = true;
        });
        expect(ended(), isNull);
        conn.say(() => conn.armed = false);
        expect(ended(), ReadyOutcome.abandoned);
      });
    });

    test('the next wait starts without the last one\'s observation', () {
      waiting((clock, ended) {
        conn.say(() => conn.busy = true);
        conn.say(() => conn.busy = false);
        expect(ended(), ReadyOutcome.abandoned);

        ReadyOutcome? second;
        waiter.wait(_unit).then((o) => second = o);
        conn.say(() {});
        clock.flushMicrotasks();
        expect(second, isNull, reason: 'this one has not started yet either');
      });
    });
  });

  group('the cap', () {
    test('a link that sits there is given up at twenty seconds, not before', () {
      waiting((clock, ended) {
        conn.say(() => conn.busy = true);
        clock.elapse(ReadyWaiter.deadline - const Duration(milliseconds: 1));
        expect(ended(), isNull);
        clock.elapse(const Duration(milliseconds: 1));
        expect(ended(), ReadyOutcome.timedOut);
      });
    });

    test('a wait that ended earlier leaves no timer to fire later', () {
      waiting((clock, ended) {
        conn.say(() => conn.online = true);
        expect(ended(), ReadyOutcome.ready);
        expect(clock.pendingTimers, isEmpty);
      });
    });
  });

  group('one wait at a time', () {
    test('a second wait ends the first, and only the second goes on', () {
      waiting((clock, ended) {
        conn.say(() => conn.busy = true);
        ReadyOutcome? second;
        waiter.wait(_unit).then((o) => second = o);
        expect(ended(), ReadyOutcome.abandoned);
        expect(second, isNull);
        conn.say(() => conn.online = true);
        clock.flushMicrotasks();
        expect(second, ReadyOutcome.ready);
        expect(ended(), ReadyOutcome.abandoned, reason: 'answered once');
      });
    });

    test('abandoning with nothing in flight does nothing', () {
      waiter
        ..abandon()
        ..abandon();
      expect(conn.heard, isTrue, reason: 'it still listens for the next wait');
      waiter.dispose();
    });

    test('dispose answers the caller and stops listening', () {
      fakeAsync((clock) {
        ReadyOutcome? got;
        waiter.wait(_unit).then((o) => got = o);
        conn.say(() => conn.busy = true);
        waiter.dispose();
        clock.flushMicrotasks();
        expect(got, ReadyOutcome.abandoned,
            reason: 'a caller left waiting would never resume');
        expect(conn.heard, isFalse);
        expect(clock.pendingTimers, isEmpty);
      });
    });
  });
}
