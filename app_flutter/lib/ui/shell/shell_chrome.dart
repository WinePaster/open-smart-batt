// The frame around the pages: the brand bar with the connection pill, the
// header of the wide-layout rail and the full-screen buttons. Moved out of
// main.dart unchanged (design 0118 M2). A `part` of the shell that shows them.
part of 'root_shell.dart';

/// Exit route 2 of 3 for full-screen mode (design 0062 Q1).
///
/// 🔴 Three properties of this button are requirements, not styling:
///
///   * **it never fades out.** A control that disappears after N seconds is the
///     same failure this project shipped twice already (home editor button,
///     FB-70's rename pencil), except here it is the ONLY exit an iPhone user
///     has — iOS has no back button;
///   * **its tap target is at least 40×40 dp.** FB-70 was a fully working
///     rename feature behind a 14×14 dp hit box, and users deleted and re-added
///     devices instead of finding it. `fullscreen_mode_test.dart` F5 measures
///     this rather than merely asserting the widget exists;
///   * **it carries a tooltip and a semantics label**, so the icon alone does
///     not have to explain itself.
class _FullscreenExitButton extends StatelessWidget {
  const _FullscreenExitButton({required this.onPressed});

  final VoidCallback onPressed;

  /// Minimum tap target. Named so the test can assert against the same number
  /// the widget is built from, instead of a literal copied into both places.
  static const double kMinTapTarget = 40;

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context).fullscreenExit;
    return Positioned(
      top: 8,
      right: 8,
      child: Semantics(
        button: true,
        label: label,
        child: Material(
          // Translucent rather than opaque: it sits on top of the grid, and the
          // card under it should stay readable.
          color: context.colors.panel.withValues(alpha: 0.72),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: Tooltip(
            message: label,
            child: InkWell(
              onTap: onPressed,
              customBorder: const CircleBorder(),
              child: const SizedBox(
                width: kMinTapTarget,
                height: kMinTapTarget,
                child: Icon(Icons.fullscreen_exit, size: 22),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// App bar showing the brand mark + a live connection-state pill (mockup
/// `.appbar` / `.conn`). The pill surfaces the current link state; where a tap
/// on it goes is the shell's decision ([_RootShellState._openConnectionTarget]).
class _BrandAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _BrandAppBar({
    required this.onOpenConnection,
    this.onEnterFullscreen,
    this.showBrand = true,
  });

  /// Draw the mark and the brand name. False only in the landscape shell,
  /// where the mark sits at the top of the rail instead (design 0105 P2, mock
  /// §2) — the bar then carries just the two controls.
  final bool showBrand;

  /// Where the connection pill goes — see [_RootShellState._openConnectionTarget]
  /// for the rule and why design 0046 R2 survives it.
  final VoidCallback onOpenConnection;

  /// Enter full screen (design 0062). Null on every tab but 主頁, and this is
  /// the ONLY way in — design 0062 Q1 rules out a gesture for entering, so an
  /// accidental double tap can never remove the chrome the user is using.
  ///
  /// 🔴 It is also the ONLY action icon left in this bar, and that is deliberate
  /// (owner ruling 2026-08-15, from the field: 「但看不到」). It used to sit to
  /// the left of an equally grey 18 px `Icons.tune`, so the bar offered two
  /// muted glyphs of the same weight and neither read as the one you wanted.
  /// The `tune` twin was the WEAKER of the two to lose: the home editor already
  /// has a labelled entry at the foot of the grid ([HomePage.onEdit] /
  /// `_EditLayoutRow`), added 2026-08-07 for this exact reason, whereas full
  /// screen has no second route in at all. So `tune` is gone from here, and
  /// what remains is bigger (22 px) and drawn in the body text colour rather
  /// than `muted`.
  ///
  /// ⚠️ NOT amber. Amber is what the connection pill turns while CONNECTING,
  /// two icons to the right — a permanently amber glyph beside it would read as
  /// a status light rather than a button.
  final VoidCallback? onEnterFullscreen;

  @override
  Size get preferredSize => const Size.fromHeight(58);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      titleSpacing: 16,
      toolbarHeight: 58,
      title: !showBrand ? null : Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: context.colors.panel,
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              border: Border.all(color: context.accent.accent, width: 1.4),
            ),
            child: Icon(Icons.bolt, size: 18, color: context.accent.accent),
          ),
          const SizedBox(width: 10),
          // 🔵 FB-108 — `Flexible`, and this is a fix in its own right. The
          // brand text was unbounded in a `Row` inside the bar, so on a 320 dp
          // phone at a large text scale the bar OVERFLOWED rather than
          // shortening anything (measured 2026-09-02: 191 px past the right
          // edge in the fixed-advance test font). Adding a word to the action
          // beside it would have made that worse; ellipsising the brand name
          // is the one thing in this bar that can be lost without losing
          // information the user needs.
          Flexible(
            child: Text(
              // Owner ruling 2026-12-24 (review Q7): the edition's own mark.
              AppConfigScope.of(context).wordmark,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
                color: context.colors.text,
              ),
            ),
          ),
        ],
      ),
      actions: [
        // 🔵 **FB-108 (2026-09-02) — the glyph travels with the word**, the
        // same correction the history chart's own full-screen entry took in
        // the same batch (`history_trend_card.dart`).
        //
        // 🔴 This button has been reported once already: 2026-08-15, from the
        // field, verbatim 「但看不到」 — and the answer then was to make it
        // bigger (22 px) and drop `muted` for the body colour, while leaving it
        // wordless. It is still the only way in (design 0062 Q1 rules out a
        // gesture), and this project has now been told four times that a
        // wordless entry is one nobody finds (FB-70 / FB-103 / FB-107 / FB-108).
        if (onEnterFullscreen != null)
          Semantics(
            button: true,
            label: AppLocalizations.of(context).fullscreenEnter,
            child: InkWell(
              onTap: onEnterFullscreen,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                // 40 px floor on both axes (FB-70) — the height is this
                // padding plus the 22 px glyph.
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Word first, glyph second — the bar reads left-to-right
                    // into this control, so a leading glyph would put the
                    // unlabelled thing back in the reported position.
                    Text(
                      AppLocalizations.of(context).fullscreenEnter,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.colors.text,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(Icons.fullscreen,
                        size: 22, color: context.colors.text),
                  ],
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 14),
          child: Center(child: _ConnectionPill(onTap: onOpenConnection)),
        ),
      ],
    );
  }
}

/// [_ConnectionPill.presentationOf], reachable from tests.
@visibleForTesting
(bool, Color, String) connectionPillPresentation(ConnectionController conn) =>
    _ConnectionPill.presentationOf(conn);

/// Compact connection indicator (mockup `.conn` pill). Green when a link is
/// ready (the primary, or a secondary with no primary — 2026.11.19/004), amber
/// while connecting, danger-red otherwise.
class _ConnectionPill extends StatelessWidget {
  const _ConnectionPill({required this.onTap});

  final VoidCallback onTap;

  /// The link state as the pill draws it: (demo, colour, label). Shared with
  /// the rail's compact pill (design 0105 P2), so a rotation cannot change
  /// what the status SAYS.
  static (bool, Color, String) presentationOf(ConnectionController conn) {
    // 🔴 Four link states, four fixed status colours — never the accent. Pick
    // green as your theme and `CONNECTING` would be `CONNECTED`; the pill is
    // the app's most-read status and the two labels differ by one word.
    // `accent_classification_test.dart` drives exactly this case.
    //
    // design 0097 review: a demo link is never `CONNECTED` — that word under a
    // banner saying no device is connected contradicts itself, and it was in
    // every store screenshot. Amber, the banner's colour.
    final demo = isDemoDeviceId(conn.connectedDeviceId);
    final (Color color, String label) = switch (conn.linkState) {
      BleLinkState.ready when demo => (AppSemantics.warn, 'DEMO'),
      BleLinkState.ready => (AppSemantics.good, 'CONNECTED'),
      BleLinkState.connecting ||
      BleLinkState.connected => (AppSemantics.warn, 'CONNECTING'),
      BleLinkState.disconnecting => (AppSemantics.warn, 'CLOSING'),
      // 2026.11.19/004: no primary link, but secondaries streaming (design
      // 0103 allows it) — connected, not OFFLINE.
      BleLinkState.disconnected when conn.isAnyOnline =>
        (AppSemantics.good, 'CONNECTED'),
      BleLinkState.disconnected => (AppSemantics.danger, 'OFFLINE'),
    };
    return (demo, color, label);
  }

  @override
  Widget build(BuildContext context) {
    final conn = context.watch<ConnectionController>();
    final (demo, color, label) = presentationOf(conn);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: context.colors.panel,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          border: Border.all(color: context.colors.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(demo ? Icons.science_outlined : Icons.bluetooth,
                size: 13, color: color),
            const SizedBox(width: 6),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                letterSpacing: 0.5,
                color: context.colors.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The top of the landscape rail (design 0105 P2): the brand mark — or, on a
/// phone on its side, where the top bar is gone, the connection status in its
/// place (mock §5 right). The pill taps through to where the bar's pill goes.
///
/// ⚠️ The compact rail carries NO mark, a deliberate departure from mock §5:
/// measured on a 844×390 dp emulator (2026-11-13) the mark, the pill, four
/// labelled tabs and the full-screen button did not fit 390 dp less the
/// status bar, and the button — 主頁's only way into full screen — ended up
/// below the fold. The mark is the one item that says nothing.
class _RailHeader extends StatelessWidget {
  const _RailHeader({required this.compact, required this.onOpenConnection});

  final bool compact;
  final VoidCallback onOpenConnection;

  @override
  Widget build(BuildContext context) {
    final mark = Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: context.colors.panel,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: context.accent.accent, width: 1.4),
      ),
      child: Icon(Icons.bolt, size: 18, color: context.accent.accent),
    );
    if (!compact) {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        child: mark,
      );
    }
    final conn = context.watch<ConnectionController>();
    final (demo, color, label) = _ConnectionPill.presentationOf(conn);
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: const ValueKey('rail-connection-pill'),
            onTap: onOpenConnection,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            child: Container(
              width: 68,
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
              decoration: BoxDecoration(
                color: context.colors.panel,
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                border: Border.all(color: context.colors.line),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(demo ? Icons.science_outlined : Icons.bluetooth,
                          size: 13, color: color),
                      const SizedBox(width: 4),
                      Container(
                        width: 6,
                        height: 6,
                        decoration:
                            BoxDecoration(color: color, shape: BoxShape.circle),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  // Scaled down rather than wrapped or clipped: the rail is
                  // 80 dp wide whatever the font, and the word is the status.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 9,
                        letterSpacing: 0.5,
                        color: context.colors.text,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full screen's way in on a phone on its side, where the bar that normally
/// carries it is gone (design 0105 P2). The bar's rules travel with it: the
/// word with the glyph (FB-108), a 40 dp floor (FB-70), body colour not amber.
class _RailFullscreenButton extends StatelessWidget {
  const _RailFullscreenButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context).fullscreenEnter;
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          key: const ValueKey('rail-fullscreen'),
          onTap: onPressed,
          borderRadius: BorderRadius.circular(6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.fullscreen, size: 22, color: context.colors.text),
                  const SizedBox(height: 2),
                  SizedBox(
                    width: 68,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: context.colors.text,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
