/// OpenSmartBatt — the home grid stops following telemetry while nobody can see
/// it (2026-12-24 review, HOME-03).
///
/// The home page lives in the shell's `IndexedStack`, which BUILDS and LAYS OUT
/// its hidden children, and a route pushed over the shell keeps the shell's
/// state. Its tiles depend on [TelemetryController] (and, in a multi-link
/// build, on their own unit's part of [MultiLinkController] — HOME-04), which
/// notify on every sample — so the grid was
/// rebuilt at telemetry rate behind 裝置 / 歷史 / 設定 and behind the device
/// page, which draws the same data itself.
///
/// ## Why a gate over the providers, not a `read` in each tile
///
/// "Read without subscribing while hidden" does not work for a widget that has
/// already subscribed: a dependency on an inherited widget is only dropped when
/// the element is deactivated (`Element._ensureDeactivated`), and provider keeps
/// a plain `watch` forever once it has happened ("once subscribed to everything
/// once, it always stays subscribed to everything", `InheritedProvider`). So
/// this gate re-provides the SAME two controllers below it and holds their
/// notifications while the grid is hidden. Nothing under it changes: every
/// `watch`, `select` and `read` sees the same instance as before, and a widget
/// added later is covered without knowing this exists.
///
/// ## Hidden means
///
///   * [visible] is false — the shell passes `_tab == home`; or
///   * the shell's route is fully covered by an opaque route. That is read from
///     [TickerMode], which the [Overlay] turns off for exactly those entries,
///     and only once the covering route has finished its transition — so a
///     dialog (not opaque) keeps the grid live behind its scrim, and a pop puts
///     it back on its first frame.
///
/// ## Coming back
///
/// If anything notified while hidden, the dependents are notified once, in the
/// same build that shows the grid again: the first frame on screen is already
/// the latest value. If nothing notified, nothing rebuilds.
///
/// ⚠️ Only display may depend on these two controllers below this gate. A
/// widget here that did WORK on every notification would stop doing it while
/// the grid is hidden; today none does (connection state, alerts, names and
/// the layout come from other controllers, which are not gated).
library;

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../../state/state.dart';

/// Holds [TelemetryController] / [MultiLinkController] notifications for
/// [child] while it cannot be seen. See the library comment.
class HomeVisibilityGate extends StatefulWidget {
  const HomeVisibilityGate({
    super.key,
    required this.visible,
    required this.child,
  });

  /// Whether the home tab is the selected tab. Route coverage is detected here
  /// and need not be folded in by the caller.
  final bool visible;

  final Widget child;

  @override
  State<HomeVisibilityGate> createState() => _HomeVisibilityGateState();
}

class _HomeVisibilityGateState extends State<HomeVisibilityGate> {
  bool _shown = true;
  late final _telemetry = _HeldRelay<TelemetryController>(() => _shown);
  late final _multiLink = _HeldRelay<MultiLinkController>(() => _shown);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(HomeVisibilityGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  void _update() {
    final next = widget.visible && TickerMode.valuesOf(context).enabled;
    if (next == _shown) return;
    _shown = next;
    if (next) {
      _telemetry.flush();
      _multiLink.flush();
    }
  }

  @override
  Widget build(BuildContext context) {
    var child = widget.child;
    // Nullable lookups without listening: this widget must not rebuild on a
    // sample itself, and a surface pumped without either controller simply
    // gets no gate for it.
    final ml = Provider.of<MultiLinkController?>(context, listen: false);
    if (ml != null) {
      child = InheritedProvider<MultiLinkController>.value(
        value: ml,
        startListening: _multiLink.start,
        child: child,
      );
    }
    final tele = Provider.of<TelemetryController?>(context, listen: false);
    if (tele != null) {
      child = InheritedProvider<TelemetryController>.value(
        value: tele,
        startListening: _telemetry.start,
        child: child,
      );
    }
    return child;
  }
}

/// One re-provided controller: forwards a notification while shown, remembers
/// one while hidden.
class _HeldRelay<T extends Listenable> {
  _HeldRelay(this._shown);

  final bool Function() _shown;
  InheritedContext<T?>? _element;
  bool _pending = false;

  VoidCallback start(InheritedContext<T?> element, T value) {
    _element = element;
    void onChange() {
      if (_shown()) {
        element.markNeedsNotifyDependents();
      } else {
        _pending = true;
      }
    }

    value.addListener(onChange);
    return () {
      value.removeListener(onChange);
      if (identical(_element, element)) _element = null;
    };
  }

  /// Called in the build that shows the grid again.
  void flush() {
    if (!_pending) return;
    _pending = false;
    _element?.markNeedsNotifyDependents();
  }
}
