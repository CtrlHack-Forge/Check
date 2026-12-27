/// Modo demo: toda la app corre con datos simulados, sin Supabase.
///
///   flutter run -d chrome --dart-define=DEMO=true
///
/// Cuentas: `admin@demo.com` (Administrador), `staff@demo.com` (Staff) y
/// `super@demo.com` (Superadministrador), con cualquier contraseña. El rol sale
/// del correo SOLO en la demo (no es seguridad real). Por defecto está apagado.
const bool kDemo = bool.fromEnvironment('DEMO');

/// Con datos reales el escáner usa la cámara. `--dart-define=SCAN_SIMULATION=true`
/// agrega la simulación para enseñar la pantalla (marcada como tal y sin registrar
/// ingresos). La demo la ofrece siempre.
const bool kScanSimulation = bool.fromEnvironment('SCAN_SIMULATION');
