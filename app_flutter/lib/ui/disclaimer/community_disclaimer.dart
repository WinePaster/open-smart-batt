// The one-time community disclaimer and the marker that says it was read.
// Moved out of main.dart unchanged (design 0118 M1); main.dart exports it.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_smart_batt/l10n/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_config.dart';
import '../../data/data.dart';
import '../../theme/app_theme.dart';

// ---------------------------------------------------------------------------
// Community disclaimer (mockup startup `.modal` / `.sheet`).
// ---------------------------------------------------------------------------

/// Whether the user has acknowledged the startup disclaimer.
///
/// The body of this used to live here as a private `Disclaimer` class. Design
/// 0053 needed a second flag of exactly the same shape (the home-editor
/// tutorial), so the mechanism moved to [AckMarker] — a marker file in the
/// app-support dir, versioned so a material change to the text can re-prompt.
/// `data/ack_marker.dart` carries the reasoning for the file, including the
/// settings-table trap it avoids.
const AckMarker kDisclaimerAck = AckMarker('disclaimer_ack_v1');

/// Shows the one-time community disclaimer: non-official / non-commercial
/// notice, GitHub link, and the do-not-re-lock safety warning. Reusable from
/// Settings → 版權與免責聲明 (`重看開場聲明`).
Future<void> showCommunityDisclaimer(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0xD904060A),
    builder: (_) => const _DisclaimerDialog(),
  );
}

class _DisclaimerDialog extends StatelessWidget {
  const _DisclaimerDialog();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Owner ruling 2026-12-24 (review Q7): the mark and the edition line are
    // the build's own. Both were literals, so a pro build introduced itself
    // as the community edition on its very first screen.
    final config = AppConfigScope.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: context.colors.panel2,
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  border: Border.all(color: context.accent.accent, width: 1.4),
                ),
                child: Icon(Icons.bolt, size: 30, color: context.accent.accent),
              ),
              const SizedBox(height: 14),
              Text(
                config.wordmark,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1,
                  color: context.colors.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                switch (config.edition) {
                  AppEdition.community => l10n.disclaimerCommunityEdition,
                  AppEdition.pro => l10n.disclaimerProEdition,
                },
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  letterSpacing: 3,
                  color: context.textColors.accent,
                ),
              ),
              const SizedBox(height: 16),
              const _DisclaimerBody(),
              const SizedBox(height: 12),
              const _DoNotRelockWarning(),
              const SizedBox(height: 12),
              _GitHubButton(),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      l10n.disclaimerAcknowledgeButton,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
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

class _DisclaimerBody extends StatelessWidget {
  const _DisclaimerBody();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final muted = TextStyle(
      fontSize: 12,
      height: 1.7,
      color: context.colors.muted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.disclaimerBodyPara1, style: muted),
        const SizedBox(height: 9),
        Text(l10n.disclaimerBodyPara2, style: muted),
      ],
    );
  }
}

/// The "do not re-lock" safety warning (mockup `.warnbox`).
class _DoNotRelockWarning extends StatelessWidget {
  const _DoNotRelockWarning();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppSemantics.warn.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: AppSemantics.warn.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 15,
            color: AppSemantics.warn,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              AppLocalizations.of(context).disclaimerDoNotRelock,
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

/// GitHub link row (mockup `.ghbtn`). Opens the project URL in the external
/// browser; falls back to copying the link if no browser can handle it.
class _GitHubButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: () async {
          final l10n = AppLocalizations.of(context);
          final messenger = ScaffoldMessenger.of(context);
          final projectUrl = AppConfigScope.of(context).projectUrl;
          final uri = Uri.parse(projectUrl);
          var opened = false;
          try {
            opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
          } catch (_) {
            opened = false;
          }
          if (!opened) {
            await Clipboard.setData(ClipboardData(text: projectUrl));
            messenger.showSnackBar(
              SnackBar(
                duration: const Duration(milliseconds: 1600),
                content: Text(l10n.commonOpenBrowserFailed(projectUrl)),
              ),
            );
          }
        },
        icon: const Icon(Icons.open_in_new, size: 16),
        label: Text(
          AppLocalizations.of(context).disclaimerViewGithub,
          style: const TextStyle(fontSize: 12.5),
        ),
      ),
    );
  }
}
