// Reemplaza la página actual por otra dirección. En otras plataformas devuelve
// `false` (no hay navegador que redirigir sin dependencias nuevas).
export 'open_site_stub.dart' if (dart.library.js_interop) 'open_site_web.dart';
