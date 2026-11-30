/// OpenSmartBatt — Settings → About → 協力廠商 (pro design 0110).
///
/// One card per partner: a 2:1 banner, the name, a short introduction and up
/// to three buttons that hand off to the browser, the map app or the mail app.
/// EJ AUTO WORKSHOPS comes first (owner ruling 2026-11-25「把何先生放前面」).
///
/// The texts are the partners' own, finalised in design 0110 §2.2 / §2.3; the
/// app name inside them is injected (FB-109), the partner names are proper
/// nouns and stay literal in both languages.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:open_smart_batt/l10n/app_localizations.dart';
import '../../config/app_config.dart';
import '../../theme/app_theme.dart';
import '../widgets/industrial.dart';

/// Opens [uri] outside the app; false when nothing could take it.
typedef PartnerLauncher = Future<bool> Function(Uri uri);

Future<bool> _launchExternal(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// One button under a card.
@immutable
class PartnerLink {
  const PartnerLink(this.icon, this.label, this.uri);
  final IconData icon;
  final String Function(AppLocalizations) label;
  final Uri uri;
}

/// One card.
@immutable
class Partner {
  const Partner({
    required this.id,
    required this.name,
    required this.banner,
    required this.intro,
    required this.links,
  });

  /// Stable key for tests (`partner-<id>`).
  final String id;

  /// Proper noun, not translated.
  final String name;

  /// 2:1 asset under `assets/partners/`.
  final String banner;

  /// Paragraphs, given the localisations and the app name.
  final List<String> Function(AppLocalizations, String appName) intro;
  final List<PartnerLink> links;
}

/// The list, in display order (design 0110 §2).
final List<Partner> kPartners = [
  Partner(
    id: 'ej',
    name: 'EJ AUTO WORKSHOPS',
    banner: 'assets/partners/ej_auto_workshops.jpg',
    intro: (l, app) => [
      l.partnerEjIntro1,
      l.partnerEjIntro2(app),
      l.partnerEjIntro3,
    ],
    links: [
      PartnerLink(Icons.facebook, (l) => l.partnerLinkFacebook,
          Uri.parse('https://www.facebook.com/share/1CfRqJZ37U/')),
      PartnerLink(Icons.map_outlined, (l) => l.partnerLinkMap,
          Uri.parse('https://maps.app.goo.gl/9bXq3icvMXYJQkwR7')),
    ],
  ),
  Partner(
    id: 'moooore',
    name: 'MOOOORE',
    banner: 'assets/partners/moooore.png',
    intro: (l, app) => [
      l.partnerMooooreIntro1,
      l.partnerMooooreIntro2,
    ],
    links: [
      PartnerLink(Icons.public, (l) => l.partnerLinkWebsite,
          Uri.parse('https://m4ore.com')),
      PartnerLink(Icons.mail_outline, (l) => l.partnerLinkContact,
          Uri.parse('mailto:paster@m4ore.com')),
    ],
  ),
];

/// The About row.
class PartnersRow extends StatelessWidget {
  const PartnersRow({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SettingsLinkRow(
      key: const ValueKey('settings-partners'),
      icon: Icons.handshake_outlined,
      label: l10n.settingsPartnersLabel,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => const PartnersPage())),
    );
  }
}

class PartnersPage extends StatelessWidget {
  const PartnersPage({
    super.key,
    this.partners,
    this.launcher = _launchExternal,
  });

  /// Defaults to [kPartners]; tests may pass their own.
  final List<Partner>? partners;
  final PartnerLauncher launcher;

  Future<void> _open(BuildContext context, Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    var opened = false;
    try {
      opened = await launcher(uri);
    } catch (_) {
      opened = false;
    }
    if (opened) return;
    // Same fallback as the other About links: copy what could not be opened.
    // A mail link copies the bare address, which is what a person can paste.
    final text = uri.scheme == 'mailto' ? uri.path : uri.toString();
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(l10n.commonOpenBrowserFailed(text))));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.colors;
    final appName = AppConfigScope.of(context).appName;
    final body = TextStyle(fontSize: 15, height: 1.7, color: c.text);
    final list = partners ?? kPartners;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(
          l10n.settingsPartnersLabel,
          style: TextStyle(
              fontSize: 15, fontWeight: FontWeight.w700, color: c.text),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(15, 3, 15, 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                child: Text(l10n.partnersLead(appName),
                    style: TextStyle(fontSize: 14, color: c.muted)),
              ),
              for (final p in list) ...[
                IndustrialCard(
                  key: ValueKey('partner-${p.id}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: AspectRatio(
                          aspectRatio: 2,
                          child: Image.asset(
                            p.banner,
                            fit: BoxFit.cover,
                            // A missing or broken banner must not take the
                            // card with it: keep the slot, drop the picture.
                            errorBuilder: (_, _, _) =>
                                ColoredBox(color: c.line),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        p.name,
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: c.text),
                      ),
                      const SizedBox(height: 8),
                      for (final para in p.intro(l10n, appName))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(para, style: body),
                        ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final link in p.links)
                            OutlinedButton.icon(
                              key: ValueKey(
                                  'partner-${p.id}-${link.uri.scheme}-${link.uri.host}'),
                              icon: Icon(link.icon, size: 18),
                              label: Text(link.label(l10n)),
                              onPressed: () => _open(context, link.uri),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
