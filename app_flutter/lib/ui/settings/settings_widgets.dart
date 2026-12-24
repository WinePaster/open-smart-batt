// Small pieces several settings cards share.
// Moved out of settings_screen.dart unchanged (design 0118 S1). A `part`, so
// the names stay private to that screen.
part of 'settings_screen.dart';

/// A settings row whose value is nudged by − / +.
///
/// A stepper rather than a slider or a segmented control, and the mockup is only
/// half the reason. The other half is the ranges: 1–60 s, 1–120 min and 1–10
/// have nothing in common but "an integer with a nearest neighbour", so a
/// segmented control would need three different option lists (and would have to
/// forbid the values in between), while a slider on a 1–10 range hands a
/// three-pixel target to a feature FB-70 already showed this project cannot
/// afford to make small.
///
/// A null [onDown] / [onUp] disables that half at the end of the range rather
/// than wrapping around: wrapping turns one stray tap on "1 reminder" into "10".
class _StepperRow extends StatelessWidget {
  const _StepperRow({
    required this.label,
    required this.sub,
    required this.value,
    required this.onDown,
    required this.onUp,
    this.last = false,
    this.info,
  });

  final String label;
  final String sub;

  /// design 0114: passed through to [SettingsRow.info].
  final String? info;
  final String value;
  final VoidCallback? onDown;
  final VoidCallback? onUp;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SettingsRow(
      label: label,
      sub: sub,
      info: info,
      last: last,
      trailing: Container(
        decoration: BoxDecoration(
          color: context.colors.panel2,
          border: Border.all(color: context.colors.line),
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StepButton(
              icon: Icons.remove,
              tooltip: l10n.settingsAlertsStepDown,
              onPressed: onDown,
            ),
            SizedBox(
              width: 58,
              child: Text(
                value,
                textAlign: TextAlign.center,
                style: AppTextStyles.mono(context).copyWith(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: context.colors.text,
                ),
              ),
            ),
            _StepButton(
              icon: Icons.add,
              tooltip: l10n.settingsAlertsStepUp,
              onPressed: onUp,
            ),
          ],
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: 16),
        tooltip: tooltip,
        color: context.colors.muted,
        // The 40 dp floor again — FB-70. The mockup draws 32x30 and that is a
        // picture, not a hit box.
        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
        padding: EdgeInsets.zero,
      );
}

// ---------------------------------------------------------------------------
// shared small bits
// ---------------------------------------------------------------------------

/// Compact themed switch used by the settings rows.
///
/// A null [onChanged] renders the switch disabled but still shows its value —
/// used where a setting exists and is stored, but the platform cannot honour
/// it. Showing it disabled beats hiding it: a user who has heard of the feature
/// and cannot find it assumes they are looking in the wrong place, whereas a
/// greyed row with a reason is an answer. The stored value is left alone so the
/// choice survives a move to a platform that does support it.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Switch(
      value: value,
      onChanged: onChanged,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

class _SmallSpinner extends StatelessWidget {
  const _SmallSpinner();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: CircularProgressIndicator(strokeWidth: 2, color: context.accent.accent),
    );
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  bool danger = false,
  String? confirmLabel,
}) async {
  final l10n = AppLocalizations.of(context);
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: context.colors.panel,
      title: Text(title, style: const TextStyle(fontSize: 17)),
      content: Text(
        body,
        style: TextStyle(
            fontSize: 12.5, height: 1.6, color: context.colors.muted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n.commonCancel, style: TextStyle(color: context.colors.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            confirmLabel ?? l10n.commonConfirm,
            style: TextStyle(
                color: danger
                    ? context.textColors.danger
                    : context.textColors.accent),
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}
