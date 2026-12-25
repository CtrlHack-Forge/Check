import 'package:web/web.dart' as web;

/// `replace` y no `assign`: así «atrás» no vuelve a la redirección.
bool openSite(Uri uri) {
  web.window.location.replace(uri.toString());
  return true;
}
