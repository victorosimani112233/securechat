import 'package:flutter/material.dart';

import '../onboarding/release_notes.dart';
import '../../config/legal_links.dart';
import '../../l10n/l10n.dart';
import '../../services/app_container.dart';
import '../../widgets/azure_backdrop.dart';
import '../../widgets/azure_surface.dart';
import '../../widgets/legal_links.dart';
import '../../widgets/system_inset_padding.dart';

/// Hakkinda: surum, guvenlik ozeti ve lisanslar.
///
/// Lisans sayfasi buraya tasindi. Ayarlarda ayri bir satir olarak
/// durmuyor artik, ama KALDIRILMADI: gonderilen acik kaynak bilesenlerin
/// (vodozemac Apache-2.0 dahil) lisans ve atif metinlerinin kullaniciya
/// ulasabilir olmasi bir yukumluluk. Uygulamalarin alisildik yeri de burasi.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Surum bilgisi yerel koprunun topladigi teshis verisinden geliyor.
    // Ayri bir paket eklemek yerine var olan kaynak kullanildi: yeni bir
    // bagimlilik, dogrulama listesine yeni bir girdi demek.
    final metadata = AppContainerScope.of(
      context,
    ).diagnosticsRuntime?.reporter.metadata;
    final version = metadata == null
        ? '—'
        : '${metadata.versionName} (${metadata.versionCode})';

    return AzureBackdrop(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.settings_about)),
        body: ListView(
          padding: withSystemBottomInset(
            context,
            const EdgeInsets.fromLTRB(12, 12, 12, 24),
          ),
          children: [
            AzureSurface(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              child: Column(
                children: [
                  Text(
                    'Elçim',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${l10n.about_version} $version',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            AzureSurface(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.about_security_title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n.about_security_body,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            AzureSurface(
              child: ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: Text(l10n.news_title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => ReleaseNotesScreen(
                      version: metadata?.versionName,
                      onClose: () => Navigator.of(context).pop(),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            const _ConnectionDiagnostics(),
            const SizedBox(height: 14),
            AzureSurface(
              child: ListTile(
                leading: const Icon(Icons.article_outlined),
                title: Text(l10n.settings_open_source_licenses),
                subtitle: Text(l10n.settings_open_source_licenses_desc),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Elçim',
                  applicationVersion: version,
                ),
              ),
            ),
            const SizedBox(height: 14),
            AzureSurface(
              child: Column(
                children: [
                  for (final (key, icon, title, url) in [
                    (
                      'about-privacy',
                      Icons.privacy_tip_outlined,
                      l10n.legal_privacy,
                      LegalLinks.privacy,
                    ),
                    (
                      'about-terms',
                      Icons.gavel_outlined,
                      l10n.legal_terms,
                      LegalLinks.terms,
                    ),
                    (
                      'about-child-safety',
                      Icons.child_care_outlined,
                      l10n.legal_child_safety,
                      LegalLinks.childSafety,
                    ),
                  ])
                    ListTile(
                      key: ValueKey(key),
                      leading: Icon(icon),
                      title: Text(title),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: () => openLegalPage(context, url),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Baglanti sayaclari paneli.
///
/// Veriyi `AppContainer.connectionCounters` uzerinden alir; ozellik katmani
/// `network/` ve `signaling_service.dart`'i import edemez (mimari sinir
/// testi), cevrim konteynerde yapiliyor.
class _ConnectionDiagnostics extends StatelessWidget {
  const _ConnectionDiagnostics();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final counters = AppContainerScope.of(context).connectionCounters;

    return AzureSurface(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.about_connection_title,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          if (counters == null)
            Text(
              l10n.about_connection_unavailable,
              style: Theme.of(context).textTheme.bodyMedium,
            )
          else
            StreamBuilder<ConnectionCountersView>(
              stream: counters.changes,
              initialData: counters.current,
              builder: (context, snapshot) {
                final data = snapshot.data ?? counters.current;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _row(
                      context,
                      l10n.about_connection_connects,
                      '${data.connects}',
                    ),
                    _row(
                      context,
                      l10n.about_connection_failures,
                      '${data.failures}',
                    ),
                    _row(
                      context,
                      l10n.about_connection_retries,
                      '${data.retries}',
                    ),
                    _row(
                      context,
                      l10n.about_connection_auth,
                      '${data.authRejections}',
                    ),
                    _row(
                      context,
                      l10n.about_connection_last_failure,
                      _describe(l10n.about_connection_none, data),
                    ),
                  ],
                );
              },
            ),
          const SizedBox(height: 10),
          Text(
            l10n.about_connection_hint,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
    );
  }

  static String _describe(String none, ConnectionCountersView data) {
    final category = data.lastFailureCategory;
    final at = data.lastFailureAt;
    if (category == null || at == null) return none;
    final local = at.toLocal();
    final clock =
        '${local.hour.toString().padLeft(2, '0')}.${local.minute.toString().padLeft(2, '0')}';
    final status = data.lastFailureStatus;
    // Kategori ve istisna sinifi teknik terim; cevrilmiyor ki hata
    // bildiriminde kodla birebir eslessin.
    return '$category'
        '${status == null ? '' : ' ($status)'}'
        '${data.lastFailureType == null ? '' : ' · ${data.lastFailureType}'}'
        ' · $clock';
  }

  static Widget _row(BuildContext context, String label, String value) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.bodyMedium),
            ),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ],
        ),
      );
}
