// The edits a screen saves without awaiting them: the home layout (the one in
// settings, and a vehicle's own) and the order of the cars (2026-12-24 review,
// INFRA-07).
//
// Pinned here, for each of the three:
//   * closing the app right after the edit neither loses it nor runs into the
//     closed database — the write, and the reload that follows it, are
//     registered with [PendingWrites];
//   * edit A then edit B ends as B, stored and in memory, however far A had
//     got when B was made. Nothing in the app enforces this: sqflite runs the
//     statements of one connection strictly in the order they were issued, and
//     these tests are what would notice if a change stopped relying on that;
//   * a write that fails does not stop the next one, and its error reaches the
//     caller once — registering the write must not report it a second time.
import 'dart:async';
import 'dart:io';

import 'package:flutter_blue_plus/flutter_blue_plus.dart'
    show BluetoothAdapterState;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_smart_batt/ble/ble.dart';
import 'package:open_smart_batt/data/data.dart';
import 'package:open_smart_batt/models/models.dart';
import 'package:open_smart_batt/state/state.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/db_settle.dart';

/// Inert BleService: nothing here reaches the plugin channel.
class _StubBle extends BleService {
  @override
  Stream<BluetoothAdapterState> get adapterState =>
      const Stream<BluetoothAdapterState>.empty();
  @override
  Stream<bool> get scanning => const Stream<bool>.empty();
  @override
  bool get isScanning => false;
}

/// One of the three edits. Its values are strings, so one test body reads all
/// three back the same way.
class _Edit {
  const _Edit(
    this.name, {
    required this.a,
    required this.b,
    required this.save,
    required this.inMemory,
    required this.stored,
    required this.refuse,
    this.reloads = true,
  });

  final String name;
  final String a;
  final String b;

  /// The call the screen makes.
  final Future<void> Function(AppServices s, String value) save;

  /// What the controller answers now.
  final String? Function(AppServices s) inMemory;

  /// What the database holds.
  final Future<String?> Function(Database db) stored;

  /// Where a trigger has to sit to make this write fail.
  final String refuse;

  /// Whether the controller re-reads its tables after the write.
  final bool reloads;
}

String _layout(DisplayModule m) => HomeLayout([HomeTile.module(m)]).encode();

Vehicle _car1(List<Vehicle> all) => all.firstWhere((v) => v.name == 'Car 1');

String _order(Iterable<Vehicle> all) =>
    [for (final v in all) if (v.isCar) v.name].join(', ');

final _edits = <_Edit>[
  _Edit(
    'home layout in settings',
    a: _layout(DisplayModule.speed),
    b: _layout(DisplayModule.gForce),
    save: (s, v) => s.settings.setHomeLayout(v),
    inMemory: (s) => s.settings.homeLayout,
    stored: (db) async => (await SettingsRepo(db).loadSettings()).homeLayout,
    refuse: 'INSERT ON ${Db.tableSettings}',
    reloads: false,
  ),
  _Edit(
    "a vehicle's own home layout",
    a: _layout(DisplayModule.speed),
    b: _layout(DisplayModule.gForce),
    save: (s, v) => s.vehicles
        .setHomeLayout(_car1(s.vehicles.vehicles).id, HomeLayout.decode(v)),
    inMemory: (s) => _car1(s.vehicles.vehicles).homeLayout?.encode(),
    stored: (db) async =>
        _car1(await VehicleRepo(db).getAll()).homeLayout?.encode(),
    refuse: 'UPDATE ON ${Db.tableVehicles}',
  ),
  _Edit(
    'the order of the cars',
    a: 'Car 2, Car 1, Car 3',
    b: 'Car 3, Car 2, Car 1',
    save: (s, v) => s.vehicles.reorderCars([
      for (final name in v.split(', '))
        s.vehicles.cars.firstWhere((c) => c.name == name).id,
    ]),
    inMemory: (s) => _order(s.vehicles.vehicles),
    stored: (db) async => _order(await VehicleRepo(db).getAll()),
    refuse: 'UPDATE ON ${Db.tableVehicles}',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late String path;
  late AppServices s;
  var disposed = false;

  Future<AppDatabase> openDb() =>
      AppDatabase.open(path: path, factory: databaseFactoryFfi);

  setUp(() async {
    // A real file: "what was saved" is read back by a second connection, after
    // the app has closed its own.
    final dir = await Directory.systemTemp.createTemp('osb_edits');
    addTearDown(() => dir.delete(recursive: true));
    path = p.join(dir.path, 'db.sqlite');
    s = await AppServices.create(appDatabase: await openDb(), ble: _StubBle());
    disposed = false;
    for (final name in ['Car 1', 'Car 2', 'Car 3']) {
      await s.vehicles.createCar(name);
    }
    await servicesBarrier(s);
  });
  tearDown(() async {
    if (!disposed) await s.dispose();
  });

  for (final e in _edits) {
    group(e.name, () {
      test('closing the app right after the edit keeps it', () async {
        // Three reads are already queued on the connection (a screen loading),
        // so the edit is still waiting its turn when the app closes. Reads are
        // not registered with anything; only the edit can hold the close back.
        for (var i = 0; i < 3; i++) {
          s.historyRepo.count().ignore();
        }
        Object? error;
        final edit = e
            .save(s, e.b)
            .then<void>((_) {}, onError: (Object x) => error = x);
        disposed = true;
        await s.dispose();
        await edit;
        expect(error, isNull);

        final reopened = await openDb();
        addTearDown(reopened.close);
        expect(await e.stored(reopened.db), e.b);
      });

      test('draining waits for the write and the reload behind it', () async {
        unawaited(e.save(s, e.b));
        expect(s.pending.isEmpty, isFalse);
        expect(await s.pending.drain(), isTrue);
        expect(e.inMemory(s), e.b);
        expect(await e.stored(s.appDb.db), e.b);
        expect(s.pending.isEmpty, isTrue);
      });

      test('A then B ends as B, however far A had got', () async {
        final original = e.inMemory(s);
        var aLoadedAfterB = 0;
        // A is one write and, for a vehicle, three reads. After [steps] turns
        // of the connection A has finished that many of them, so the sweep
        // runs from "A has not started" to "A is over".
        for (var steps = 0; steps <= 6; steps++) {
          final seen = <String?>[];
          void note() => seen.add(e.inMemory(s));
          s.settings.addListener(note);
          s.vehicles.addListener(note);

          final first = e.save(s, e.a);
          for (var i = 0; i < steps; i++) {
            await dbBarrier(s.appDb.db);
          }
          final beforeB = seen.length;
          final second = e.save(s, e.b);
          await Future.wait([first, second]);

          final why = 'B made after $steps turns; memory went $seen';
          expect(e.inMemory(s), e.b, reason: why);
          expect(await e.stored(s.appDb.db), e.b, reason: why);
          // …and on the way there it never went back: once B is in memory,
          // nothing older replaces it.
          expect(seen.skipWhile((v) => v != e.b).toSet(), {e.b}, reason: why);
          if (seen.skip(beforeB).contains(e.a)) aLoadedAfterB++;

          s.settings.removeListener(note);
          s.vehicles.removeListener(note);
          // Back to where it started, for the next round.
          await e.save(s, original ?? _layout(DisplayModule.chart));
        }
        if (e.reloads) {
          expect(aLoadedAfterB, greaterThan(0),
              reason: 'the sweep must include the case in question: a reload '
                  'started by A that finishes after B was made');
        }
      });

      test('a write that fails does not stop the next one', () async {
        final db = s.appDb.db;
        await db.execute('CREATE TEMP TRIGGER refuse BEFORE ${e.refuse} '
            "BEGIN SELECT RAISE(ABORT, 'refused'); END");
        // Issued back to back; the connection runs them in this order.
        final first = e.save(s, e.a);
        final open = db.execute('DROP TRIGGER refuse');
        final second = e.save(s, e.b);
        await expectLater(first, throwsA(isA<DatabaseException>()));
        await open;
        await second;
        expect(e.inMemory(s), e.b);
        expect(await e.stored(db), e.b);
      });

      test('a failure is reported once, to the caller', () async {
        final db = s.appDb.db;
        await db.execute('CREATE TEMP TRIGGER refuse BEFORE ${e.refuse} '
            "BEGIN SELECT RAISE(ABORT, 'refused'); END");

        /// The errors nobody handled while [body] and the database ran.
        Future<List<Object>> unhandled(Future<void> Function() body) async {
          final errors = <Object>[];
          final over = Completer<void>();
          runZonedGuarded(() async {
            await body();
            await settleServices(s);
            over.complete();
          }, (x, _) => errors.add(x));
          await over.future;
          return errors;
        }

        Object? caught;
        expect(await unhandled(() async {
          try {
            await e.save(s, e.a);
          } catch (x) {
            caught = x;
          }
        }), isEmpty, reason: 'the caller handled it');
        expect(caught, isA<DatabaseException>());

        // A caller that does not wait still finds out the way it always did:
        // one unhandled error, which the app writes to the diagnostic log.
        final dropped = await unhandled(() async => unawaited(e.save(s, e.b)));
        expect(dropped, [isA<DatabaseException>()]);
      });
    });
  }
}
