/// Sitio público donde compran los asistentes. Se cambia con
/// `--dart-define=SITE_URL=https://...`.
const String kSiteUrl = String.fromEnvironment('SITE_URL', defaultValue: 'https://check-seven-alpha.vercel.app');

/// Si [route] es `/comprar`, la página del sitio a la que debe ir; si no, `null`.
Uri? buyerRedirectFor(String route) {
  final uri = Uri.tryParse(route);
  return uri?.path == '/comprar' ? buyerSiteUri(uri!.queryParameters['evento']) : null;
}

/// Página de compra del sitio; con [eventId] abre directamente ese evento.
Uri buyerSiteUri([String? eventId]) => Uri.parse(kSiteUrl).replace(
      path: '/eventos.html',
      queryParameters: eventId == null || eventId.isEmpty ? null : {'evento': eventId},
    );
