// The private widgets of the device page: tabs, header, rows, badges, the
// connect button and the notes. Moved out of devices_page.dart unchanged
// (design 0118 D1). A `part`, so the names stay private to that page.
part of 'devices_page.dart';

/// The two sub-tabs, with live counts (design 0055 §4.5).
///
/// The counts are not decoration: they are what makes "there is nothing here"
/// legible from the OTHER tab, which is the whole hazard a split introduces.
/// design 0106 Phase 4: a section title in the grouped saved list (mock ④).
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    // Same label as the vehicle pages (mock ④ `.gh`), so a group reads the
    // same wherever a vehicle's name heads a list.
    return VehicleSectionLabel(title);
  }
}

class _SubTabs extends StatelessWidget {
  const _SubTabs({
    required this.controller,
    required this.savedCount,
    required this.scanCount,
    required this.scanning,
  });

  final TabController controller;
  final int savedCount;
  final int scanCount;
  final bool scanning;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return TabBar(
      controller: controller,
      labelColor: context.textColors.accent,
      unselectedLabelColor: context.colors.muted,
      indicatorColor: context.accent.accent,
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: context.colors.line,
      labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      unselectedLabelStyle:
          const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      tabs: [
        Tab(
          height: 44,
          child: _TabLabel(text: l10n.devicesTabSaved, count: savedCount),
        ),
        Tab(
          height: 44,
          child: _TabLabel(
            text: l10n.devicesTabScan,
            count: scanCount,
            leading: _ScanDot(active: scanning),
          ),
        ),
      ],
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({required this.text, required this.count, this.leading});

  final String text;
  final int count;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 7)],
        Flexible(child: Text(text, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: context.colors.panel2,
            border: Border.all(color: context.colors.line),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            '$count',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: context.colors.muted,
            ),
          ),
        ),
      ],
    );
  }
}

// ---- sub-widgets ---------------------------------------------------------

/// Page header: title + rescan button (mockup `.devhead`).
class _Header extends StatelessWidget {
  const _Header({required this.scanning, required this.onRescan});

  final bool scanning;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Flexible, not a bare Text: the title and the rescan pill are the
          // only two children of a `spaceBetween` Row, so a title that does not
          // fit has nowhere to go and the Row overflows. That overflow draws
          // the debug stripes ONLY in a debug build — in release it is a silent
          // clip, which is how it survived to 2026-08-14 unnoticed (measured at
          // 37 px on a 320 pt surface). Widths here are not hypothetical:
          // `app.dart` multiplies the system text scale by
          // `AppTheme.baseTextScale = 1.15` (the default Large text size) and
          // does NOT cap it, so a user at 2.0 renders this at 2.3×, and
          // `Select device` / `Rescan` are wider than the Chinese strings.
          Flexible(
            child: Text(
              l10n.devicesSheetTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                letterSpacing: 0.5,
                fontWeight: FontWeight.w700,
                color: context.colors.text,
              ),
            ),
          ),
          // rescan pill (mockup `.rescan`).
          InkWell(
            onTap: scanning ? null : onRescan,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              decoration: BoxDecoration(
                color: context.colors.panel2,
                border: Border.all(color: context.colors.line),
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (scanning)
                    SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: context.accent.accent,
                      ),
                    )
                  else
                    Icon(Icons.power_settings_new,
                        size: 13, color: context.textColors.accent),
                  const SizedBox(width: 6),
                  Text(
                    scanning ? l10n.devicesScanning : l10n.devicesRescan,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.textColors.accent,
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

/// Pulsing amber dot (mockup `@keyframes pulse`).
class _ScanDot extends StatefulWidget {
  const _ScanDot({required this.active});

  final bool active;

  @override
  State<_ScanDot> createState() => _ScanDotState();
}

class _ScanDotState extends State<_ScanDot>
    with SingleTickerProviderStateMixin {
  // 🔴 Built EAGERLY, not `late final … = AnimationController(…)`. While
  // `active` is false nothing in `build` touches the field, so the lazy form
  // was first evaluated inside `dispose()` — which creates a Ticker, which
  // looks up `TickerMode` on an element that is already deactivated, which
  // trips a framework assertion. It survived unnoticed in the bottom sheet
  // because no test ever disposed that sheet with the scan idle.
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
    if (widget.active) unawaited(_c.repeat(reverse: true));
  }

  @override
  void didUpdateWidget(_ScanDot old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) {
      unawaited(_c.repeat(reverse: true));
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
      _c.value = 1;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: widget.active
          ? Tween<double>(begin: 0.3, end: 1).animate(_c)
          : const AlwaysStoppedAnimation(0.45),
      child: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: context.accent.accent,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// A device row (mockup `.drow` / `.lrow`). Used for both saved + nearby.
class _DeviceRow extends StatelessWidget {
  const _DeviceRow({
    required this.alias,
    required this.aliasMuted,
    required this.meta,
    required this.signalLevel,
    required this.isConnected,
    required this.isConnecting,
    required this.onConnect,
    this.badge,
    this.onOpenDetail,
    this.onEdit,
    this.onDeclare,
    this.onDelete,
    this.onDisconnect,
    this.isVendor = false,
  });

  final String alias;
  final bool aliasMuted;
  final String meta;
  final int signalLevel;
  final bool isConnected;
  final bool isConnecting;
  final VoidCallback onConnect;

  /// One-word status, saved rows only (R21). Null on a nearby (unsaved) row.
  final ConnectionBadge? badge;

  /// This unit's page — where the row body, the [badge] and (since FB-92) the
  /// SPINNING connect button all lead.
  ///
  /// ⚠️ NOT "non-null exactly when [badge] is", which is what this said until
  /// 2026-08-21 and had not been true since design 0055 §4.1: a nearby row
  /// carries no badge (§4.6 — a wall of 未連線 is noise) and still has a page.
  /// Corrected rather than deleted because the old sentence is what would make
  /// a reader think the connect button's fallback below is unreachable on the
  /// scan tab.
  final VoidCallback? onOpenDetail;

  final VoidCallback? onEdit;

  /// design 0066 §3.7. Saved rows only, like [onEdit].
  final VoidCallback? onDeclare;

  final VoidCallback? onDelete;
  final VoidCallback? onDisconnect;
  final bool isVendor;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      decoration: BoxDecoration(
        color: context.colors.panel2,
        border: Border.all(
          color: isConnected ? AppSemantics.good : context.colors.line,
        ),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // A saved row opens its detail page; an unsaved one connects (there is
        // no detail page for a unit with no saved record). Inner
        // edit/delete/connect buttons absorb their own taps.
        onTap: onOpenDetail ??
            (isConnected || isConnecting ? null : onConnect),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  // icon tile (mockup `.dico`).
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: context.colors.bg,
                      border: Border.all(color: context.colors.line),
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    ),
                    child: Icon(Icons.battery_full,
                        size: 19, color: context.accent.accent),
                  ),
                  const SizedBox(width: 12),
                  // alias + meta + badge (mockup `.dmain`).
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                alias,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: aliasMuted
                                      ? FontWeight.w600
                                      : FontWeight.w700,
                                  color: aliasMuted
                                      ? context.colors.muted
                                      : context.colors.text,
                                ),
                              ),
                            ),
                            if (isVendor) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: context.accent.accent,
                                  borderRadius:
                                      BorderRadius.circular(AppTheme.radiusSm),
                                ),
                                child: Text('RCE',
                                    style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                        color: context.accent.onAccent)),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.mono(context).copyWith(
                            fontSize: 10.5,
                            color: context.colors.muted,
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(height: 5),
                          _StatusBadge(
                            badge: badge!,
                            label: connectionBadgeLabel(l10n, badge!),
                            onTap: onOpenDetail,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (signalLevel > 0) ...[
                    SignalBars(level: signalLevel),
                    const SizedBox(width: 10),
                  ],
                  _ConnectButton(
                    connected: isConnected,
                    connecting: isConnecting,
                    onTap:
                        isConnected ? (onDisconnect ?? onConnect) : onConnect,
                    // FB-92 (c): the spinning button is a door to THIS unit's
                    // page. [onOpenDetail] is the same destination the row body
                    // and the badge already use, and it is keyed to the same id
                    // the connect was dialled with at all three call sites — so
                    // "take me there now" cannot land on a different unit than
                    // "wait and take me there".
                    //
                    // ⛔ Deliberately NOT wired for the connected state: that
                    // button is 斷線, design 0075 §7 says 「不動」, and a
                    // disconnect does not navigate (N6).
                    onTapWhileConnecting: onOpenDetail,
                  ),
                ],
              ),
              // 🔴 A ROW OF LABELLED BUTTONS, on its own line (ruled
              // 2026-08-13). This used to be two bare glyphs wedged in beside
              // the alias: a 14 px `Icons.edit_outlined` in `muted`, wrapped in
              // an `InkWell` with NO padding and NO constraints — a 14×14 dp
              // target, no tooltip, no label — and 7 px later the DELETE key.
              //
              // A community report on 2026-08-13 asked whether renaming was
              // possible at all: 「目前如果要更改名稱，刪除再重新設定！請問是否
              // 可以直接更改名稱？」. It always was — `DeviceRepo.updateAlias`,
              // `DeviceController.rename` and the rename dialog have all
              // shipped for months. What the reporter could not find was the
              // pencil, and the thing they found instead was the bin 7 px to
              // its right.
              //
              // This is the SECOND time the same failure mode has shipped; see
              // `home_page.dart`'s `onEdit` for 2026-08-07's ("沒有這個功能呢",
              // about an 18 px grey `Icons.tune`). The conclusion recorded
              // there is the one applied here: A CONTROL NOBODY FINDS IS A
              // CONTROL THAT DOES NOT EXIST, and the honest fix is to give it a
              // word, not a louder glyph.
              //
              // Why its own line rather than beside the alias: on a 320 pt
              // phone the alias row's free width is ~107 dp once the icon tile,
              // the signal bars and the connect pill have taken theirs — enough
              // for two 14 px glyphs and nothing else. That measurement is what
              // produced the glyphs in the first place. The full card width is
              // ~264 dp, which fits both words with room between them.
              //
              // And they sit at OPPOSITE ENDS (`spaceBetween`) instead of 7 px
              // apart, because one of them is destructive and the report we are
              // answering is most likely a mis-tap of exactly that one.
              //
              // 🔴 A [Wrap], not a [Row] — changed 2026-08-17 when design 0066
              // added a THIRD action ("型號") between the two. `app.dart`
              // MULTIPLIES the system text scale by `AppTheme.baseTextScale`
              // (under the default Large text size) and never clamps it, and
              // three words do not fit a 320 pt card the way two did. A `Row` of three loose [Flexible]s caps each at a
              // third of the card, which at that width ellipsises 重新命名 down
              // to 重新… — and a control whose WORD has been clipped is the FB-70
              // failure mode wearing a longer label, since the word is the whole
              // reason the glyphs were replaced.
              //
              // `WrapAlignment.spaceBetween` keeps the wide-screen behaviour
              // intact: on one line the three sit exactly where a `spaceBetween`
              // Row put them, so RENAME and the destructive REMOVE are still at
              // opposite ends (`devices_page_test` measures that gap). When they
              // do not fit, REMOVE drops to a second line at full width instead
              // of being shortened — a longer card, not a clipped word.
              if (onEdit != null || onDeclare != null || onDelete != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (onEdit != null)
                      _RowAction(
                        icon: Icons.edit_outlined,
                        label: l10n.devicesAliasRenameTitle,
                        onTap: onEdit!,
                      ),
                    // design 0066 §3.7: the owner placed it beside 重新命名, and
                    // it sits BETWEEN the two so that the destructive one keeps
                    // the far edge to itself — the 2026-08-13 report this row
                    // was rebuilt for was most likely a mis-tap of that one.
                    if (onDeclare != null)
                      _RowAction(
                        icon: Icons.category_outlined,
                        label: l10n.declaredRowAction,
                        onTap: onDeclare!,
                      ),
                    if (onDelete != null)
                      _RowAction(
                        icon: Icons.delete_outline,
                        label: l10n.devicesRemove,
                        danger: true,
                        onTap: onDelete!,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A per-row action: a word, an icon, and a target you can actually hit.
///
/// 🔴 The minimum height is 40 dp on purpose — both platforms' accessibility
/// guidance puts the floor there (Material 48, HIG 44), and what this replaces
/// was an unpadded [InkWell] around a 14 px [Icon], i.e. 14×14 dp. See the
/// comment at its call site for the report that produced it.
///
/// The [label] is the accessible name too: it is real [Text], so a screen
/// reader announces "重新命名" rather than the icon's nothing, and the [Tooltip]
/// carries the same word for a long-press. Nobody has to press it to find out.
class _RowAction extends StatelessWidget {
  const _RowAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Draws in the danger colour. Set on removal — the word alone is not much
  /// of a warning next to a button that only renames something.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color =
        danger ? context.textColors.danger : context.colors.muted;
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        child: Container(
          // 🔴 No `alignment:` — a [Container] with one wraps its child in an
          // [Align], which EXPANDS to the incoming constraints. Under the
          // caller's loose [Flexible] that made this button exactly half the
          // card wide, so the two ended up edge to edge with a zero gap: the
          // 7 px crowding this whole change is about, rebuilt at 372 px.
          constraints: const BoxConstraints(minHeight: 40, minWidth: 40),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            border: Border.all(
              color: danger
                  ? AppSemantics.danger.withValues(alpha: 0.45)
                  : context.colors.line,
            ),
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              // Flexible + ellipsis. The caller is a [Wrap] since 2026-08-17, so
              // this button now sizes to its own content and only meets this
              // clamp when ONE label alone is wider than the whole card — a
              // large accessibility font on a narrow phone. Before that the
              // caller capped it at half the row; the clamp is kept because the
              // failure it prevents (an overflow stripe, silent in release) is
              // unchanged, and a shortened word still says more than the glyph
              // this replaced.
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One word of status, and the way to the rest of it (R21 / T-new-6).
///
/// 🔴 It is an [InkWell], not a coloured [Container]. Design 0046 §3.1: "the
/// badge must not be the only way out — FB-53's lesson is precisely that the app
/// stopped trying and the only clue was that the spinner had gone." Tapping it
/// lands on the device's own page, where the full copy and the retry button are.
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.badge,
    required this.label,
    this.onTap,
  });

  final ConnectionBadge badge;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = switch (badge) {
      ConnectionBadge.connected => AppSemantics.good,
      // 🔴 Harder to get right than the connection pill: the badge's fill AND
      // border are both derived from this one colour (see `_badgeChip`), so an
      // accent-driven `connecting` would make the whole capsule identical to
      // `connected` — text aside. Fixed status colours only (design 0064).
      ConnectionBadge.connecting => AppSemantics.warn,
      ConnectionBadge.notAnswering => AppSemantics.warn,
      ConnectionBadge.failed => AppSemantics.danger,
      ConnectionBadge.offline => context.colors.muted,
    };
    // The word is text, so it takes the text version of the same status
    // (design 0117); dot, wash, frame and chevron keep [color].
    final textColor = switch (badge) {
      ConnectionBadge.connected => context.textColors.good,
      ConnectionBadge.connecting ||
      ConnectionBadge.notAnswering =>
        context.textColors.warn,
      ConnectionBadge.failed => context.textColors.danger,
      ConnectionBadge.offline => context.colors.muted,
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            // Flexible + ellipsis, matching the `meta` line one row up in the
            // same Column — that one already had `maxLines: 1` and this one did
            // not, which is what an omission looks like rather than a choice.
            // `mainAxisSize.min` asks for the intrinsic width but cannot create
            // it: this pill sits in the row's middle column, squeezed between
            // the signal bars and the connect button, and a long status word
            // overflowed by 80 px on a 320 pt surface (2026-08-14). Truncating
            // to `Reconnec…` is the honest failure — the untruncated version
            // silently clipped the chevron too, so the control stopped looking
            // like something you could tap.
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700,
                  color: textColor,
                ),
              ),
            ),
            const SizedBox(width: 3),
            Icon(Icons.chevron_right, size: 11, color: color),
          ],
        ),
      ),
    );
  }
}

/// Connect / connected pill (mockup `.dbtn.go` / `.dbtn.on2`).
class _ConnectButton extends StatelessWidget {
  const _ConnectButton({
    required this.connected,
    required this.connecting,
    required this.onTap,
    this.onTapWhileConnecting,
  });

  final bool connected;
  final bool connecting;
  final VoidCallback onTap;

  /// What the button does WHILE IT IS SPINNING (FB-92, owner's ruling (c),
  /// 2026-08-21): 「還在連的時候再按一次 ＝ 我不想等，現在就過去」 — open this
  /// unit's page now instead of waiting for `ready` to open it.
  ///
  /// 🔴 THIS IS A DECISION, NOT AN INHERITANCE. Pressing a spinning button
  /// already opened the detail page before this parameter existed, and it did
  /// so BY ACCIDENT: `onTap: connecting ? null : onTap` leaves the [InkWell]
  /// inert but does NOT absorb the gesture, so the press fell through to the
  /// row body — and the row body is a door (design 0055 §4.1). The behaviour
  /// was right and its provenance was a hit-test detail: anyone who later gave
  /// this button an opaque background, a `GestureDetector`, an
  /// `AbsorbPointer`, or simply reordered the stack would have deleted a
  /// shipped behaviour without touching a line that mentions it. Naming it
  /// makes it survive that.
  ///
  /// 🔑 AND IT IS SAFE BECAUSE OF WHAT IT IS NOT. While [connecting] the
  /// connect callback ([onTap]) is unreachable from this widget, so a second
  /// press CANNOT reach `connect()` / `connectToSaved()`. That is the entire
  /// point of FB-92 §6.1: `connect()` opens by tearing down whatever link is
  /// there, so a second dial 1.0–1.1 s in kills the link that is forming —
  /// `2026.08.18-008.md` §3.3 mechanism ③, four taps for one link. This
  /// callback navigates and does nothing else.
  ///
  /// Null leaves the old inert button, which is correct for a row that has no
  /// page to go to.
  final VoidCallback? onTapWhileConnecting;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (connected) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.transparent,
            border: Border.all(color: AppSemantics.danger),
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
          child: Text(
            l10n.devicesDisconnect,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: context.textColors.danger,
            ),
          ),
        ),
      );
    }
    return InkWell(
      // 🔵 FB-92 / owner's ruling (c), 2026-08-21. This used to be
      // `connecting ? null : onTap`. The `null` still stands for "a second
      // press must not reach the radio" — that half is unchanged and is what
      // protects the forming link — but the tap is no longer DISCARDED, it is
      // ANSWERED: see [onTapWhileConnecting] for why the answer is a
      // navigation and why the old `null` was not really a refusal at all.
      onTap: connecting ? onTapWhileConnecting : onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: context.accent.accent,
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        ),
        child: connecting
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: context.accent.onAccent,
                ),
              )
            : Text(
                l10n.devicesConnect,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                  color: context.accent.onAccent,
                ),
              ),
      ),
    );
  }
}

/// Adapter-off / unauthorized banner (mockup `.warnbox` tone). D.2: when
/// [unauthorized] the message points at the OS Settings (the Bluetooth
/// *permission* was denied — a radio toggle won't help) and exposes a deep-link
/// pill via [onOpenSettings]; otherwise it's the plain "turn on Bluetooth" note.
class _AdapterOffNote extends StatelessWidget {
  const _AdapterOffNote({
    this.unauthorized = false,
    this.onOpenSettings,
  });

  final bool unauthorized;
  final Future<void> Function()? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        // Was `const Color(0x12F6A821)` / `0x47F6A821` — the amber spelled out
        // in hex, invisible to every search for `AppColors.`. Design 0064
        // keeps this frame on the FIXED warning tone; the danger was never
        // that it would stop following the accent, it is that the next person
        // copies a bare hex for a BRAND surface and nothing ever finds it.
        // Alpha written as the original byte over 255 so "the value did not
        // change" is arithmetic rather than trust.
        color: AppSemantics.warn.withValues(alpha: 0x12 / 255),
        border:
            Border.all(color: AppSemantics.warn.withValues(alpha: 0x47 / 255)),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              size: 15, color: AppSemantics.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              // The permission case says so (2026-12-24 review, DEVHIST-06):
              // "turn on Bluetooth" is the wrong instruction when the radio is
              // on and the app is not allowed to use it.
              unauthorized
                  ? l10n.devicesConnectFailedBluetoothUnauthorized
                  : l10n.devicesAdapterOff,
              style: TextStyle(
                  fontSize: 11,
                  height: 1.5,
                  color: context.textColors.warn),
            ),
          ),
          if (unauthorized && onOpenSettings != null) ...[
            const SizedBox(width: 8),
            InkWell(
              onTap: () => unawaited(onOpenSettings!.call()),
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: context.colors.panel2,
                  // Same frame, same fixed amber: this pill is outlined and
                  // labelled in the warning box's own colour, so it reads as
                  // part of the frame rather than as an action in the app's
                  // accent. Themed, the box would be two colours.
                  border: Border.all(
                      color: AppSemantics.warn.withValues(alpha: 0x47 / 255)),
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.settings,
                        size: 13, color: context.textColors.warn),
                    const SizedBox(width: 6),
                    Text(
                      l10n.navSettings,
                      style: TextStyle(
                          fontSize: 11, color: context.textColors.warn),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Muted placeholder when a section has no entries.
class _EmptyHint extends StatelessWidget {
  const _EmptyHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          text,
          style: TextStyle(fontSize: 11.5, color: context.colors.muted),
        ),
      ),
    );
  }
}
