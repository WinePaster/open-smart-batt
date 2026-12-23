/// OpenSmartBatt — saved-device controller (mockup screen 3).
///
/// Owns the list of user-remembered batteries + their editable aliases for the
/// quick-reconnect flow. Backed by [DeviceRepo]; the BLE id is the stable key.
library;

import 'package:flutter/foundation.dart';

import '../data/data.dart';
import '../models/models.dart';
import 'settings_controller.dart';

/// ChangeNotifier over the `saved_devices` table.
class DeviceController extends ChangeNotifier {
  /// [settings] is optional so a harness that exercises only the device list
  /// keeps constructing this as before; the app always passes it (see
  /// [rebind] for the one thing it is needed for).
  DeviceController(this._repo, {SettingsController? settings})
      // ignore: prefer_initializing_formals
      : _settings = settings;

  final DeviceRepo _repo;

  /// Told when a rebind re-keys home tiles — see [rebind].
  final SettingsController? _settings;

  List<SavedDevice> _devices = const [];
  bool _loaded = false;

  /// Saved devices, most-recently-seen first (nulls last).
  List<SavedDevice> get devices => _devices;

  /// True once the table has been read at least once.
  bool get loaded => _loaded;

  /// Reload the saved-device list.
  Future<void> load() async {
    _devices = await _repo.getSavedDevices();
    _loaded = true;
    notifyListeners();
  }

  /// True if [id] is currently in the saved list.
  bool isSaved(String id) => _devices.any((d) => d.id == id);

  /// The saved entry for [id], or null.
  SavedDevice? deviceFor(String id) {
    for (final d in _devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// Display alias for [id]: the saved alias if present and non-empty,
  /// otherwise [fallback] (typically the advertised name).
  String aliasFor(String id, {String fallback = ''}) {
    final d = deviceFor(id);
    final a = d?.alias ?? '';
    return a.isNotEmpty ? a : fallback;
  }

  /// Insert/replace a saved device, then reload.
  Future<void> save(SavedDevice device) async {
    await _repo.upsertSavedDevice(device);
    await load();
  }

  /// Convenience: save a freshly-connected device with an alias (mockup's
  /// post-connect "儲存裝置" dialog).
  Future<void> saveNew(
    String id,
    String alias, {
    String name = '',
    DateTime? lastSeen,
    double? lastValue,
    ProductClass productClass = ProductClass.unknown,
  }) {
    return save(SavedDevice(
      id: id,
      alias: alias,
      name: name,
      lastSeen: lastSeen ?? DateTime.now(),
      lastValue: lastValue,
      productClass: productClass,
    ));
  }

  /// Rename an existing device (mockup alias edit pencil), then reload.
  Future<void> rename(String id, String alias) async {
    await _repo.updateAlias(id, alias);
    await load();
  }

  /// Re-key the saved record [oldId] to [newId] — design 0077, FB-93.
  ///
  /// 🔴 **The caller must have verified identity on the wire first** (0077
  /// §6.2). This method carries no check of its own; `DeviceRepo.rebind` says
  /// what that costs.
  ///
  /// ⚠️ **The reload is not housekeeping, it is half the feature.** The scope
  /// resolver wired in `AppServices` reads `deviceFor(id)?.formerIds` out of
  /// this controller's in-memory list, so until [load] has run again the app
  /// still believes the unit has no former ids — and its history stays
  /// invisible, which is precisely the symptom FB-93 is about.
  ///
  /// 🔴 **And the settings controller is the other half (2026-12-24 review).**
  /// The repo moves the home tiles in the database in the same transaction as
  /// the record — that is what keeps the two together or not at all, and it
  /// stays there. But [SettingsController] holds its own copy of the layout
  /// and saves the WHOLE settings row from it, so without
  /// [SettingsController.rebindHomeLayout] the next save of any setting put
  /// the old ids back. It is called with no await between the commit and the
  /// call, so the in-memory copy is moved before anything else can run — see
  /// that method for why it transforms memory rather than re-reading the row.
  /// Vehicle layouts need nothing here: [VehicleController] re-reads its
  /// tables when this list's id set changes, and writes them field by field.
  ///
  /// Returns whether anything was written; false means a precondition was
  /// stale (see the repo).
  Future<bool> rebind(String oldId, String newId) async {
    final ok = await _repo.rebind(oldId, newId);
    if (ok) {
      // Not awaited before [load]: its in-memory half has already happened
      // by the time it returns, which is the part that has to come first.
      final layoutMoved = _settings?.rebindHomeLayout(oldId, newId);
      await load();
      await layoutMoved;
    }
    return ok;
  }

  /// Update last-seen / last-value meta for [id] (no-op if not saved).
  Future<void> touch(String id,
      {DateTime? lastSeen, double? lastValue, int? lastSoc}) async {
    if (!isSaved(id)) return;
    await _repo.touch(id,
        lastSeen: lastSeen, lastValue: lastValue, lastSoc: lastSoc);
    await load();
  }

  /// Persist the resolved product class / cosmetic pack label for [id] (design
  /// 0001 §5 Phase 5). No-op if the device is not saved or already at [value].
  Future<void> setProductClass(String id, ProductClass value) async {
    final existing = deviceFor(id);
    if (existing == null || existing.productClass == value) return;
    await _repo.setProductClass(id, value);
    await load();
  }

  /// The dashboard layout stored for [id].
  ///
  /// An unsaved device — and an id of `null` — has no layout of its own and
  /// gets [DisplayLayout.defaults], which draws today's screen. The dashboard
  /// therefore never has to special-case "not saved yet".
  DisplayLayout layoutFor(String? id) =>
      id == null ? DisplayLayout.defaults : deviceFor(id)?.displayLayout ?? DisplayLayout.defaults;

  /// Persist the dashboard layout for [id] (design 0034 Q3: bound to the
  /// device). No-op if the device is not saved or already at [value].
  ///
  /// Saving is NOT done implicitly here. A device the user declined to name is
  /// one they declined to remember, and quietly adding it to the saved list as
  /// a side effect of changing a watchface would put a row in the device
  /// picker that they never asked for. The settings row disables itself
  /// instead, and says why.
  Future<void> setDisplayLayout(String id, DisplayLayout value) async {
    final existing = deviceFor(id);
    if (existing == null || existing.displayLayout == value) return;
    await _repo.setDisplayLayout(id, value);
    await load();
  }

  /// Persist the device's own BLE address (0x38 MAC) and/or full serial for
  /// [id] (design 0027 §3.2). No-op if the device is not saved or if every
  /// supplied value already matches what is stored, so a live connection's
  /// repeated 0x38 frames do not each cost a DB write + reload.
  Future<void> setIdentity(String id, {String? mac, String? serial}) async {
    final existing = deviceFor(id);
    if (existing == null) return;
    final macChanged = mac != null && mac != existing.mac;
    final serialChanged = serial != null && serial != existing.serial;
    if (!macChanged && !serialChanged) return;
    await _repo.setIdentity(
      id,
      mac: macChanged ? mac : null,
      serial: serialChanged ? serial : null,
    );
    await load();
  }

  /// The declaration stored for [id] — [DeclaredModel.none] when the device is
  /// not saved or its owner has not answered (design 0066).
  DeclaredModel declaredFor(String? id) =>
      id == null ? DeclaredModel.none : deviceFor(id)?.declared ?? DeclaredModel.none;

  /// Persist what the owner says [id] is (design 0066). No-op if the device is
  /// not saved — §3.7: an unsaved unit has no row to write into, which is why
  /// the entrance is on saved rows only.
  ///
  /// 🔴 NOT short-circuited on `value == existing.declared`, unlike
  /// [setProductClass] / [setDisplayLayout]. Those two are called repeatedly by
  /// the wire and the early-return exists to stop a live frame costing a write
  /// per second. This one is called once, by a person pressing 儲存, and
  /// re-submitting an unchanged form must still refresh `declaredAt` — R2's
  /// "which cohort filled this in" is the whole reason that column exists, and
  /// "they confirmed it again today" is a different fact from "they typed it in
  /// August and never looked again".
  ///
  /// 🔴 It cannot and must not disturb `productClass`; see [DeviceRepo.setDeclaredModel].
  Future<void> setDeclaredModel(String id, DeclaredModel value) async {
    if (deviceFor(id) == null) return;
    await _repo.setDeclaredModel(id, value);
    await load();
  }

  /// Persist this unit's warning settings (design 0080 §3.6). No-op when the
  /// device is not saved — §3.6.3: an unsaved unit has no row to write into, and
  /// the alert screen's entrance says so rather than saving on the user's behalf
  /// (a device they declined to name is one they declined to remember, the same
  /// position [setDisplayLayout] takes).
  ///
  /// 🔴 Takes the WHOLE record rather than a field at a time, and there is no
  /// early return on "nothing changed". Both are deliberate:
  ///
  ///   * the five columns are written as one form (see
  ///     [DeviceRepo.setAlertSettings]), so a per-field setter would have to
  ///     re-read the other four and would be the place they get lost;
  ///   * this is called by a person pressing a control, not by the wire at 1 Hz,
  ///     so the write-per-frame worry that shaped [setProductClass] does not
  ///     apply. `SavedDevice` now carries `==`, so a caller that wants the check
  ///     can make it and the ones that do not are not paying for it.
  Future<void> setAlertSettings(SavedDevice next) async {
    if (deviceFor(next.id) == null) return;
    await _repo.setAlertSettings(
      next.id,
      enabled: next.alertEnabled,
      ov: next.alertOv,
      uv: next.alertUv,
      ot: next.alertOt,
      mutedUntilMs: next.alertMutedUntilMs,
    );
    await load();
  }

  /// Forget a saved device, then reload.
  Future<void> remove(String id) async {
    await _repo.deleteSavedDevice(id);
    await load();
  }
}
