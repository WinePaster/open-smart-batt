/// OpenSmartBatt — release cut-off auth dialog (mockup 解除斷電 flow).
///
/// The release writes mode `0x00` (`ModeArg.unlock`) paired with an auth frame
/// built from per-device runtime inputs: a `cb` derived from the dealer code
/// (selector 0x27) and a `pwSum` = 16-bit checksum of the cut-off password
/// (PROTOCOL.md). This dialog is the MANUAL fallback for both of those values —
/// the normal path derives them without asking (`releaseAuthFromDealerCode`) —
/// so it collects them and derives [AuthCredentials] locally.
///
/// 🔴 **Both sentences here were wrong until 2026-08-28, and specifically
/// wrong.** They said "the documented-safe action is
/// `switchMode(release=0x06)`" and "SAFETY: only release (mode 0x06) is sent by
/// callers of this dialog". Neither held:
///   * what is actually sent is `ModeArg.unlock` = **`0x00`**
///     (`ConnectionController.releaseCutOff`);
///   * `0x06` is not a battery code at all — it starts a SUPER-CAPACITOR's
///     self-check ([ModeArg.capacitorSelfCheck]), and a capacitor is excluded
///     from `hasCutOff`, so it can never reach this dialog.
/// That is the 2026-07-30 misread leaving one last fossil in a file about
/// safety. Corrected, not deleted, so the next reader can see which claim was
/// retired.
///
/// SAFETY (as it actually stands): callers of this dialog send `0x00`
/// (release), `0x02` (cut-off) or `0x01` (anti-theft) — never anything else,
/// and each gates its own code before opening this. The release copy
/// reproduces the mockup's "do not re-lock" warning.
///
/// 🔴 2026-12-24 review: the copy used to be the release's whatever the mode
/// — title 「復電」, "do not re-lock", 「確認解除」 — while a cut-off or a lock
/// (a black box before its dealer code arrives) put `0x02` / `0x01` on the
/// wire. The caller now passes the mode and the dialog names that action.
library;

import 'package:flutter/material.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../../protocol/protocol.dart';
import '../../theme/app_theme.dart';

/// Result of the release dialog: the auth credentials to send with the mode
/// write (from the cut-off password, or entered directly as "use my code").
///
/// 🔴 2026-12-24 review: this also carried a `skipAuth` flag, set by an
/// "experimental: send mode only" switch in the dialog. Every caller refused
/// it (a mode write always carries auth, ruling Q3), so turning the switch on
/// made Confirm close the dialog and send nothing, silently. Switch and flag
/// are both gone.
class ReleaseRequest {
  const ReleaseRequest({required this.creds});

  /// Derived auth credentials.
  final AuthCredentials creds;
}

/// Collects how to authenticate: a cut-off password, or directly-entered
/// cb/pwSum ("use my code"). Returns a [ReleaseRequest] on confirm, or null on
/// cancel/dismiss.
///
/// [initialDealerCode] pre-fills from live telemetry (selector 0x27).
/// [mode] is the run mode the credentials will be sent with — [ModeArg.unlock]
/// (the default), [ModeArg.cutOff] or [ModeArg.antiTheft] — and decides the
/// copy; any other value is refused.
Future<ReleaseRequest?> showReleaseCutOffDialog(
  BuildContext context, {
  String? initialDealerCode,
  int mode = ModeArg.unlock,
}) {
  if (mode != ModeArg.unlock &&
      mode != ModeArg.cutOff &&
      mode != ModeArg.antiTheft) {
    throw ArgumentError.value(mode, 'mode', 'no auth dialog copy for it');
  }
  return showDialog<ReleaseRequest>(
    context: context,
    barrierColor: const Color(0xD904060A), // mockup rgba(4,6,10,.85)
    builder: (_) => _ReleaseDialog(
        initialDealerCode: initialDealerCode ?? '', mode: mode),
  );
}

enum _AuthMode { password, code }

class _ReleaseDialog extends StatefulWidget {
  const _ReleaseDialog({required this.initialDealerCode, required this.mode});

  final String initialDealerCode;
  final int mode;

  @override
  State<_ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<_ReleaseDialog> {
  late final TextEditingController _dealer =
      TextEditingController(text: widget.initialDealerCode);
  final TextEditingController _password = TextEditingController();
  // "use my code" advanced direct-entry of the two 16-bit auth values.
  late final TextEditingController _cb =
      TextEditingController(text: _prefillCb(widget.initialDealerCode));
  final TextEditingController _pwsum = TextEditingController();

  _AuthMode _mode = _AuthMode.password;
  String? _error;

  /// Best-effort cb hint from the dealer code's leading 4 digits
  /// (e.g. dealer "01681234" → "168"). User can edit.
  static String _prefillCb(String dealer) {
    final d = dealer.trim();
    if (d.length < 4) return '';
    final n = int.tryParse(d.substring(0, 4));
    return n?.toString() ?? '';
  }

  @override
  void dispose() {
    _dealer.dispose();
    _password.dispose();
    _cb.dispose();
    _pwsum.dispose();
    super.dispose();
  }

  bool get _canSubmit {
    if (_mode == _AuthMode.password) {
      return _dealer.text.trim().length >= 8 && _password.text.isNotEmpty;
    }
    return _cb.text.trim().isNotEmpty && _pwsum.text.trim().isNotEmpty;
  }

  void _submit() {
    if (!_canSubmit) return;
    try {
      final AuthCredentials creds;
      if (_mode == _AuthMode.password) {
        creds = AuthCredentials(
          cb: CommandBuilder.cbFromFieldCb(_dealer.text.trim()),
          pwSum: CommandBuilder.passwordChecksum(_password.text),
        );
      } else {
        creds = AuthCredentials(
          cb: CommandBuilder.parseAuthValue(_cb.text),
          pwSum: CommandBuilder.parseAuthValue(_pwsum.text),
        );
      }
      Navigator.of(context).pop(ReleaseRequest(creds: creds));
    } on FormatException {
      final l10n = AppLocalizations.of(context);
      setState(() => _error = l10n.releaseDialogErrorAuthFormat);
    } catch (_) {
      final l10n = AppLocalizations.of(context);
      setState(() => _error = l10n.releaseDialogErrorDealerLength);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // The cut-off and lock reuse their risk dialog's title and confirm label,
    // so the action keeps one name from the first dialog to the second. No
    // warn box for them: its text is about the release, and the risk dialog
    // they just passed already states the consequence.
    final release = widget.mode == ModeArg.unlock;
    final title = switch (widget.mode) {
      ModeArg.cutOff => l10n.cutOffDialogTitle,
      ModeArg.antiTheft => l10n.lockDialogTitle,
      _ => l10n.commonReleaseCutOff,
    };
    final confirm = switch (widget.mode) {
      ModeArg.cutOff => l10n.cutOffDialogConfirm,
      ModeArg.antiTheft => l10n.lockDialogConfirm,
      _ => l10n.releaseDialogConfirm,
    };
    return Dialog(
      insetPadding: const EdgeInsets.all(26),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        // design 0105 P5: scrollable. On a phone on its side with the
        // keyboard up there is ≈ 140 dp for this dialog; where everything
        // fits the scroll view is exactly the column's height, so a portrait
        // phone sees no change.
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: context.colors.text,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                release ? l10n.releaseDialogBody : l10n.modeAuthDialogBody,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.6,
                  color: context.colors.muted,
                ),
              ),
              const SizedBox(height: 14),
              // mode segmented control
              SegmentedButton<_AuthMode>(
                segments: [
                  ButtonSegment(
                      value: _AuthMode.password,
                      label: Text(l10n.releaseDialogAuthModePassword)),
                  ButtonSegment(
                      value: _AuthMode.code,
                      label: Text(l10n.releaseDialogAuthModeCode)),
                ],
                selected: {_mode},
                onSelectionChanged: (s) => setState(() {
                  _mode = s.first;
                  _error = null;
                }),
              ),
              const SizedBox(height: 12),
              if (_mode == _AuthMode.password) ...[
                TextField(
                  controller: _dealer,
                  style: TextStyle(fontSize: 14, color: context.colors.text),
                  cursorColor: context.accent.accent,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: l10n.releaseDialogDealerCodeHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _password,
                  style: TextStyle(fontSize: 14, color: context.colors.text),
                  cursorColor: context.accent.accent,
                  obscureText: true,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: l10n.releaseDialogPasswordHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
              ],
              if (_mode == _AuthMode.code) ...[
                TextField(
                  controller: _cb,
                  style: TextStyle(fontSize: 14, color: context.colors.text),
                  cursorColor: context.accent.accent,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: l10n.releaseDialogCbHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pwsum,
                  style: TextStyle(fontSize: 14, color: context.colors.text),
                  cursorColor: context.accent.accent,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: l10n.releaseDialogPwSumHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.all(12),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 6),
                Text(_error!,
                    style: TextStyle(
                        fontSize: 11, color: context.textColors.danger)),
              ],
              if (release) ...[
                const SizedBox(height: 14),
                _WarnBox(text: l10n.releaseDialogWarnBox),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _Btn(
                      label: l10n.commonCancel,
                      filled: false,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: _Btn(
                      label: confirm,
                      filled: true,
                      onTap: _canSubmit ? _submit : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Amber warning box (mockup `.warnbox`).
class _WarnBox extends StatelessWidget {
  const _WarnBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppSemantics.warn.withValues(alpha: 0.07),
        border: Border.all(color: AppSemantics.warn.withValues(alpha: 0.28)),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded,
              size: 15, color: AppSemantics.warn),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: context.textColors.warn,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn({required this.label, required this.filled, this.onTap});

  final String label;
  final bool filled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: filled
              ? (enabled
                  ? context.accent.accent
                  : context.accent.accent.withValues(alpha: 0.4))
              : context.colors.panel2,
          border: Border.all(
            color: filled ? Colors.transparent : context.colors.line,
          ),
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: filled ? context.accent.onAccent : context.colors.muted,
          ),
        ),
      ),
    );
  }
}
