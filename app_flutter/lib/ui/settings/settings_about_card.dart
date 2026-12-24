// The about card of the settings screen.
// Moved out of settings_screen.dart unchanged (design 0118 S1). A `part`, so
// the names stay private to that screen.
part of 'settings_screen.dart';

// ---------------------------------------------------------------------------
// 關於 / About
// ---------------------------------------------------------------------------

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  // Shared with the Play listing row and the launch notice (review Q4), so
  // all three open a URL — and fall back to copying it — the same way.
  Future<void> _copy(BuildContext context, String url) =>
      openExternalUrlOrCopy(context, url);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final config = AppConfigScope.of(context);
    return IndustrialCard(
      heading: l10n.settingsAboutHeading,
      child: Column(
        children: [
          SettingsRow(
            label: l10n.settingsVersionLabel,
            sub: l10n.settingsVersionSub(
              config.appName,
              config.edition.label(l10n),
            ),
            trailing: FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (context, snap) {
                final v = snap.hasData
                    ? 'v${snap.data!.version} (+${snap.data!.buildNumber})'
                    : '…';
                return Text(
                  v,
                  style: AppTextStyles.mono(context).copyWith(
                    color: context.colors.muted,
                  ),
                );
              },
            ),
          ),
          // Android-only: iOS updates come via TestFlight / the App Store, and
          // GitHub releases carry only the Android APK, so hide this on iOS.
          //
          // design 0092 §8.1: also hidden when the edition has no release
          // channel of its own. The row would otherwise offer a DIFFERENT app
          // as this one's update.
          //
          // Owner ruling 2026-12-24 (review Q4): a build whose channel moved to
          // Google Play gets a row that opens the listing INSTEAD. The GitHub
          // check behind 「檢查更新」 would answer "up to date" for ever, since
          // GitHub Releases stopped at v0.7.50.
          if (!Platform.isIOS && config.movedToPlayStoreUrl != null)
            SettingsLinkRow(
              key: const ValueKey('settings-play-update'),
              icon: Icons.system_update_alt,
              label: l10n.settingsStoreUpdateLabel,
              sub: l10n.settingsStoreUpdateSub,
              onTap: () => _copy(context, config.movedToPlayStoreUrl!),
            )
          else if (!Platform.isIOS && config.updateRepo != null)
            SettingsLinkRow(
              key: const ValueKey('settings-check-update'),
              icon: Icons.system_update_alt,
              label: l10n.settingsCheckUpdateLabel,
              onTap: () => runUpdateCheck(context, manual: true),
            ),
          SettingsLinkRow(
            icon: Icons.code,
            label: l10n.settingsGithubLabel,
            onTap: () => _copy(context, kGithubUrl),
          ),
          SettingsLinkRow(
            icon: Icons.description_outlined,
            label: l10n.settingsProtocolDocLabel,
            onTap: () => _copy(context, kProtocolUrl),
          ),
          // pro design 0110: EJ AUTO WORKSHOPS and MOOOORE.
          const PartnersRow(),
          // pro design 0109: drawn only when the build carries the list.
          const ThanksListRow(),
          SettingsLinkRow(
            icon: Icons.link,
            label: l10n.settingsCopyrightLabel,
            onTap: () => _showAbout(context),
            last: true,
          ),
        ],
      ),
    );
  }
}

void _showAbout(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  unawaited(showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: context.colors.panel,
      title: Text(l10n.settingsAboutDialogTitle, style: const TextStyle(fontSize: 17)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.settingsAboutDialogBody,
              style: TextStyle(
                  fontSize: 12.5, height: 1.7, color: context.colors.muted),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppSemantics.warn.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                border: Border.all(color: AppSemantics.warn.withValues(alpha: 0.28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 15, color: AppSemantics.warn),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.settingsAboutDialogWarning,
                      style: TextStyle(
                          fontSize: 11,
                          height: 1.5,
                          color: context.textColors.warn),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(l10n.commonClose,
              style: TextStyle(color: context.textColors.accent)),
        ),
      ],
    ),
  ));
}
