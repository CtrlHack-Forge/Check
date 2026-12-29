<p align="center">
  <img src="app/assets/branding/check_logo_horizontal.svg" alt="CHECK" width="360">
</p>

# CHECK

Plataforma de operaciones para locales y organizadores de eventos (La Paz, Bolivia): venta de
entradas con pago verificado manualmente, un QR por persona y control de acceso en puerta.

**Objetivo:** que el local publique eventos, venda y controle el ingreso sin pasarelas de pago,
con inventario consistente y trazabilidad de cada decisión.

## Estado (23/12/2026)

> Las migraciones 01–24 están aplicadas en producción (`lvejfwatzdqpzftjraut`); falta la 25. El proyecto
> temporal `CHECK-DEV` **ya no se usa**: las validaciones «en Supabase DEV» de la tabla son del
> 27/11/2026. Pendientes: [docs/ESTADO_Y_FASES.md](docs/ESTADO_Y_FASES.md).

| Funcionalidad | Estado |
|---|---|
| Reglas de eventos, borrador, QR en borrador | Validado en Supabase DEV (SQL) |
| Categorías, cupos, aforo, precios históricos, eliminación | Validado en Supabase DEV (SQL) |
| Máximo 3 pedidos activos por teléfono y sin sobreventa | Validado en Supabase DEV con solicitudes HTTP simultáneas |
| Prueba de 14 días, restricciones comerciales, planes | Validado en Supabase DEV (SQL) · interfaz probada con widgets |
| MFA TOTP exigido en la base y recuperación | Validado en Supabase DEV con sesiones simuladas · **falta prueba con autenticador real** |
| Registro con código OTP | Implementado · **falta configurar la plantilla y validar con un correo real** |
| Google OAuth | Implementado · **pendiente de validación manual** |
| Avisos de vencimiento | Panel implementado · envío por correo programado y probado con un proveedor simulado · **falta elegir proveedor y activarlo** |
| Corte de las 10:00: aviso al administrador | Validado en Supabase DEV (SQL) · interfaz probada con widgets |
| Demo | Validada con pruebas · **sin despliegue público** |

## Arquitectura

| Pieza | Tecnología | Carpeta |
|---|---|---|
| App única: comprador, administrador del local, staff y superadministrador | Flutter 3.38 (Web, Android, iOS) | `app/` |
| Backend | Supabase: Auth, PostgreSQL con RLS, RPC `SECURITY DEFINER`, triggers, Realtime, `pg_cron`, Edge Functions (Deno) | `supabase/` |
| Sitio público | HTML, CSS y JavaScript estáticos (**no usa npm**: no hay `package.json`) | `website/` |

Las reglas de negocio se exigen en la base (triggers, RLS y funciones); la interfaz solo las
explica. No hay servidor intermedio ni pasarela de pago.

```
app/
  lib/        config · data · services · screens · widgets · staff · proto (comprador y superadmin)
  env/        dev.example.json (copia a dev.json, ignorado por git)
  test/       unitarias, de widgets y demo
supabase/
  migrations/ 01 … 23 (ver tabla)
  functions/  create-staff · create-venue · mfa-reset
  tests/      regresión SQL e integration/ (concurrencia por HTTP)
website/      sitio y tests/ de navegador
docs/         reglas, despliegue, configuración de Auth, super admin
```

## Instalación y ejecución

Requisitos: Flutter 3.38+, y para las pruebas de integración y navegador Python 3.10+, Node 22+ y
Edge o Chrome.

```bash
cd app
flutter pub get

flutter run -d chrome --dart-define=DEMO=true                  # demo, sin backend
flutter run -d chrome                                          # producción: datos reales

flutter build web [--dart-define=DEMO=true]

# Sitio público (estático)
python -m http.server 8000 --directory website
```

### Entornos y variables (`--dart-define`)

| Entorno | Variables | Notas |
|---|---|---|
| Demo | `DEMO=true` | **No inicializa Supabase**: datos simulados, sin límite de tiempo, no activa pruebas. Cuentas `admin@demo.com`, `staff@demo.com`, `super@demo.com` (cualquier contraseña) |
| Desarrollo | `APP_ENV=dev`, `SUPABASE_URL`, `SUPABASE_ANON_KEY` | Sin proyecto activo desde que se dejó `CHECK-DEV`. En `app/env/dev.json`; muestra la cinta «DEV» y la app no arranca si apunta a producción |
| Producción | `APP_ENV=prod` (por defecto) | URL y clave publicable por defecto en `supabase_config.dart` |

Las claves *publishable* son públicas por diseño. **Nunca** pongas la `service_role` en la app ni
en el repositorio.

## Migraciones

| # | Contenido | Producción |
|---|---|---|
| 01–05, 06–13, 10a, 10b | Esquema base, pedidos, staff, ajustes, superadmin | Aplicadas |
| 14 | Auditoría de estados, prueba, categorías | Aplicada |
| 15 | Revoca el `UPDATE` directo del estado | Aplicada |
| 16 | Teléfono normalizado | Aplicada |
| 17 | Reglas de borrador y QR en borrador | Aplicada |
| 18 | Inventario, aforo, auditoría de categorías | Aplicada |
| 19 + 22 | Prueba por local, planes, restricciones, avisos | Aplicadas |
| 20 | MFA exigido y recuperación | Aplicada |
| 21 | Revocar sesiones al restablecer MFA | Aplicada |
| 23 | Aviso de pagos sin revisar tras las 10:00 del día del evento | Aplicada |
| 24 | Ventas en puerta y cierre de caja | Aplicada |
| 25 | Envío por correo de los avisos de vencimiento | **Pendiente** |

Interruptores de despliegue en `platform_settings` (apagados por defecto): `commercial_gate`
(restricciones comerciales) y `mfa_required`.

## Autenticación, roles y permisos

- **Roles** (tabla `profiles`, no escribibles por el cliente): `super_admin` (plataforma, sin
  datos de compradores ni personal), `admin` (local), `staff` (permisos `scanQr`,
  `verifyPayments`, `viewGuests`, `createTickets`, `viewEvents`). El comprador es anónimo y
  consulta su pedido con un token. El registro público solo crea `admin`.
- **Entrada:** la app abre en el **registro** (en iniciar sesión si el registro está cerrado). No hay
  selectores de tipo de usuario ni de plataforma.
  **Registro:** formulario → código OTP → datos pendientes → panel. **Inicio de sesión:**
  credenciales → rol real → panel. Con sesión activa, `/registro` lleva al panel; al cerrar sesión
  se vuelve a iniciar sesión.
- **Compradores:** compran en el sitio (`eventos.html`), sin cuenta: eligen categorías, reservan,
  ven los datos de pago del local, avisan «Ya pagué» y reciben sus QR. Cada pedido tiene un enlace
  privado (`eventos.html#pedido=<id>.<token>`) y queda en «Mis pedidos» de ese navegador. Las reglas
  se validan en la base (`create_order`, `get_order`, `declare_payment`, `cancel_order`). En la app,
  `/comprar` redirige a `eventos.html` y conserva `?evento=<id>`; solo la demo mantiene ahí la compra
  simulada. El sitio de destino se cambia con `--dart-define=SITE_URL=...`. Los eventos ficticios solo aparecen en
  `eventos.html?demo`, con compra simulada.
- **Sitio en local:** no necesita configuración: lee el catálogo real y la compra queda desactivada.
  Para probar la compra con otro proyecto de Supabase, copia `website/config.local.example.json` a
  `website/config.local.json` (no se versiona) con su URL y clave publicable. Prueba sin base:
  `node website/tests/checkout.mjs`.
- **Contraseñas:** mínimo 8, frases permitidas.
- **MFA:** administradores y superadministradores usan TOTP (`/mfa`). La base exige `aal2`, un
  factor vigente y un código posterior al último restablecimiento.
- **OTP, SMTP, MFA y Google OAuth** (pasos exactos): [docs/configuracion-auth.md](docs/configuracion-auth.md).
- **Recuperación de MFA:** [docs/super-admin.md](docs/super-admin.md).

## Reglas de negocio (resumen)

Detalle y las 22 decisiones aprobadas: [docs/reglas-negocio-v1.md](docs/reglas-negocio-v1.md).

- **Locales:** el administrador completa nombre y datos de cobro. El superadministrador crea
  locales con prueba (sin iniciarla) o con plan verificado, y puede suspenderlos.
- **Eventos:** `borrador → activo → en vivo → finalizado` (`activo → borrador` y
  `activo → finalizado`). Volver a borrador exige motivo y no tener ventas ni ingresos; las
  reservas siguen su curso. Todo cambio queda en `event_status_log`.
- **Categorías e inventario:** la suma de cupos no supera el aforo; un cupo no baja de lo
  comprometido; precios históricos intactos; cambios en `ticket_type_log`; solo se elimina una
  categoría sin historial. Toda entrada manual pertenece a una categoría.
- **Órdenes y reservas:** 15 minutos desde el servidor; pago informado conserva cupo; rechazo
  libera; máximo 3 pedidos activos por teléfono; el importe lo calcula el servidor.
- **Control de acceso:** un QR por persona, sin reingreso; en borrador no se admite ni se consume.
  **La validación es solo en línea: no hay operación offline.**
- **Prueba gratuita:** 14 días, activación manual, una por local. Sin prueba ni plan: preparar en
  borrador, sin publicar ni vender. Al vencer: no hay publicaciones ni ventas nuevas, pero se
  resuelven pagos, se controlan accesos y se conservan los datos.
- **Corte de las 10:00** del día del evento (hora de Bolivia): si quedan pagos informados sin
  revisar, **solo se avisa** al administrador; no se anulan ni se liberan cupos.
- **Avisos:** 7, 3, 1 días y al vencer (panel; el correo falta activarlo).
- **Planes:** el superadministrador los activa tras verificar el pago; no hay cobro automático.
  El sitio publica Starter Bs 150, Pro Bs 350 y Local Premium Bs 600 al mes; en la base
  `plan_limits.price_bs` sigue en 0 y la app no muestra precios.

## Pruebas

| Comando | Qué cubre | Último resultado (27/11/2026) |
|---|---|---|
| `cd app && flutter analyze` | Análisis estático | Sin hallazgos |
| `flutter test` | Unitarias y de widgets (con dobles) | 55 aprobadas, 45 omitidas por requerir demo |
| `flutter test --dart-define=DEMO=true` | Lo anterior y suites demo | 82 + 18 aprobadas en dos corridas (4 archivos superaron el tiempo de compilación en la primera) |
| `supabase/tests/18_events_inventory.sql` | Eventos, inventario, expiración (SQL real) | 50/51; el fallo era de la prueba, corregida y verificada aparte |
| `supabase/tests/19_trial_commercial.sql` | Prueba, restricciones, planes, avisos | 47/48; llevó a la migración 22, verificada aparte |
| `supabase/tests/20_mfa_isolation.sql` | MFA, recuperación, aislamiento entre locales | 55/55 |
| `supabase/tests/23_sessions_cutoff.sql` | Revocación de sesiones y aviso de las 10:00 | 11/11 |
| `python supabase/tests/integration/concurrency_orders.py` | Concurrencia real por HTTP | 5/5 |
| `python supabase/tests/integration/api_security.py` | API pública anónima: tablas, funciones, Edge Functions | 9/9 |
| `supabase/tests/24_scanner_door.sql` | Puerta como staff: ingreso, reingreso, borrador, búsqueda manual, permisos | 33/33 (27/12/2026, Postgres temporal local) |
| `supabase/tests/25_door_sales_cash.sql` | Venta en puerta, reintentos, permisos, cierre de caja | 37/37 (27/12/2026, Postgres temporal local) |
| `supabase/tests/26_trial_notice_emails.sql` | Cola de avisos por correo: permisos, reintentos, reemplazos | 26/26 (29/12/2026, Postgres temporal local) |
| `node --experimental-strip-types --test supabase/tests/functions/send_notices.test.mjs` | Envío de avisos con proveedor simulado | 10/10 (29/12/2026) |
| `node website/tests/checkout.mjs` | Compra y demostración con backend simulado | Aprobada (24/12/2026) |
| `node website/tests/navigation.mjs` | Entrada y `organizadores.html` en navegador real | Aprobada (24/12/2026) |
| `node website/tests/app_demo.mjs` | App demo en navegador real | 8/9: «adelante» del navegador no funciona tras retroceder |

Las pruebas SQL **nunca** se ejecutan en producción; terminan en una excepción `RESULTS: …` que
revierte todo. Sin `CHECK-DEV`, se corren en un Postgres temporal local con Supabase simulado:
`cd supabase/tests/local && npm ci && npm test`. `14_status_audit_trial.sql` es histórica. La de
concurrencia y la de la API necesitan un proyecto de Supabase que no sea producción: hoy no hay
ninguno.

La integración continua está en `.github/workflows/pruebas.yml`. No hay pruebas de extremo a
extremo con sesiones reales.

## Pendiente y limitaciones conocidas

- Configurar OTP, SMTP, contraseña mínima y Google en los paneles.
- Proveedor de correo para OTP a usuarios reales y avisos de vencimiento.
- Falta un despliegue público de la demo: los botones del sitio llevan a la app real.
- La app real está en `check-demo-three.vercel.app` (nombre de proyecto engañoso).
- En la app, el botón «adelante» del navegador no recupera la pantalla tras retroceder.
- Ventas en puerta y cierre de caja: la base está lista; falta publicar la app y probarlo con un evento real.
- Sin implementar: operación offline.
- Protección contra contraseñas filtradas: requiere plan Pro de Supabase.
- El menú de secciones del sitio se oculta en móvil (diseño actual).

## Despliegue y recuperación

Orden de migraciones, compatibilidad, reversión, pruebas posteriores y eliminación de
`CHECK-DEV` (`xcvmdtaxymuvudppmqjs`, ya sin uso; solo con confirmación): [docs/despliegue.md](docs/despliegue.md).

---

Visión de integración futura: [docs/vision-clandest.md](docs/vision-clandest.md) · CHECK — La Paz, Bolivia
