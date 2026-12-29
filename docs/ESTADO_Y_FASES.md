# CHECK — Estado actual y fases sugeridas

Fecha del análisis: 15/12/2026. Rama: `develop` (último commit `98f1551`).

> **Alcance y límites.** Se armó con `README.md`, el historial de git, `docs/` y las notas de
> trabajo del 28/11/2026, más una verificación parcial del 15/12/2026: el sitio publicado en Vercel
> carga, producción tiene 4 locales, `commercial_gate` y `mfa_required` están en `false`, y una
> compra de prueba llegó hasta «Ya pagué» y se canceló. **No se verificaron en vivo las migraciones
> 14–23, las Edge Functions ni los avisos de seguridad, y no se ejecutó ninguna suite de pruebas.**

## 1. Resumen

CHECK es una plataforma para locales y organizadores de eventos en La Paz, Bolivia: venta de
entradas con pago verificado manualmente (sin pasarela), un QR por persona y control de acceso en
puerta.

| Pieza | Tecnología | Carpeta |
|---|---|---|
| App (administrador, staff, superadmin) | Flutter (Web, Android, iOS) | `app/` |
| Backend | Supabase: Auth, PostgreSQL con RLS, RPC, triggers, Realtime, `pg_cron`, Edge Functions | `supabase/` |
| Sitio público y compra | HTML/CSS/JS estático | `website/` |

Las reglas de negocio se exigen en la base de datos; la interfaz solo las explica.

## 2. Qué está hecho

### Backend y reglas de negocio
- Migraciones 01–25 escritas; la 25 **sin aplicar** (ver F5-01); la 24 aplicada en producción el 28/12/2026 (ver F5-03); 14–23 aplicadas en producción (`lvejfwatzdqpzftjraut`) el 28/11/2026
  según el registro de trabajo.
- Ciclo de vida del evento con auditoría, categorías con cupos y aforo, precios históricos,
  máximo 3 pedidos activos por teléfono y sin sobreventa.
- Prueba gratuita de 14 días, restricciones comerciales y planes (interruptor apagado).
- MFA TOTP exigido en la base, con recuperación y revocación de sesiones (interruptor apagado).
- Aviso al administrador de pagos sin revisar tras el corte de las 10:00.
- 3 Edge Functions: `create-staff`, `create-venue`, `mfa-reset`. Una cuarta, `send-notices`, sin desplegar.

### App
- Registro con OTP, inicio de sesión por rol, paneles de administrador, staff y superadmin.
- Gestión de eventos, categorías, personal, pagos, avisos de vencimiento (panel).
- Demo sin backend (`DEMO=true`) y simulación de escaneo (siempre en la demo; con datos reales solo con `SCAN_SIMULATION=true`).

### Sitio web
- Landing, página de organizadores y catálogo de eventos.
- Compra sin cuenta: categorías, reserva, datos de pago, «Ya pagué», enlace privado del pedido.
- Publicado en Vercel (`check-seven-alpha.vercel.app`); la demo pública está en un proyecto aparte.
- Probado el 15/12/2026 en producción: catálogo, detalle, reserva, datos de pago, «Ya pagué»,
  enlace privado y «Mis pedidos».

### Pruebas registradas (27/11/2026)
- `flutter analyze` sin hallazgos; pruebas unitarias y de widgets aprobadas.
- SQL de regresión: 50/51, 47/48, 55/55, 11/11 (los fallos fueron de las pruebas y se corrigieron).
- Concurrencia por HTTP 5/5; seguridad de la API anónima 9/9.

## 3. Qué falta

Hay **28 pendientes** repartidos en las fases de la sección 4. No hay lista aparte: cada tarea
vive en la tabla de su fase, con su ID (`F1-01`) y, entre paréntesis, el número que tenía en las
versiones anteriores de este documento. El pendiente 1 (escáner) se dividió en tres partes para que
ambas personas participen en la Fase 2, así que hay **30 filas** de trabajo.

| Fase | Filas | Pendientes originales |
|---|---|---|
| 1. Verificar producción | 3 | 2, 8, 28 |
| 2. Escáner de cámara | 3 (partes de 1 pendiente) | 1 |
| 3. Seguridad e interruptores | 5 | 3, 4, 5, 6, 7 |
| 4. Pulido para compradores y piloto | 5 | 22, 23, 24, 25, 26 |
| 5. Funcionalidad de operación | 5 | 9, 10, 11, 12, 13 |
| 6. Calidad y cierre | 9 | 14, 15, 16, 17, 18, 19, 20, 21, 27 |

## 4. Fases

Leyenda. **Prioridad:** Alta, Media, Baja. **Dificultad:** Baja (horas), Media (días), Alta
(semana o más; es una estimación mía, no medida). **Estado:** Pendiente, Parcial.
**Responsable:** persona y, tras el guion, el tipo de trabajo (Backend, Frontend, Pruebas). Las
dependencias usan los IDs de esta sección.

### Fase 1 — Verificar producción (sin cambios de código)

- **Qué queremos:** comprobar que producción funciona de punta a punta antes de construir encima.
- **Antes de empezar:** acceso a Supabase y Vercel de producción; una cuenta de administrador de
  «Local de Revisión» y un correo real para el registro; el evento de prueba activo (ver F1-03).
- **En paralelo:** Roger hace F1-01 y F1-03 (van en cadena) y Geraldine hace F1-02, que es
  independiente. F3-05, F6-01 y las tareas de la Fase 4 pueden empezar ya.
- **Resultado:** una compra de prueba llega a un QR válido y no hay hallazgos de nivel ERROR nuevos.

| ID | Tarea | Prioridad | Dependencias | Dificultad | Estado | Responsable |
|---|---|---|---|---|---|---|
| F1-01 (2) | Prueba real en producción. Registro con correo real (código OTP). Completar la compra: aprobación o rechazo por el administrador, emisión y vista del QR. Ya probado el 15/12/2026: catálogo, reserva, datos de pago, «Ya pagué» y cancelación. | Alta | — | Media | Parcial | Roger — Pruebas |
| F1-02 (8) | Revisar los avisos de seguridad (`get_advisors`) de producción. Sin hallazgos ERROR nuevos. **Hecho el 17/12/2026:** 0 ERROR y 3 tipos de WARN (detalle debajo de la tabla). | Alta | — | Baja | Hecho | Geraldine — Backend |
| F1-03 (28) | Residuos de la prueba: el evento «PRUEBA CHECK (borrar)» (`8a985708-9689-42c2-8651-b3798da7f5ae`, «Local de Revisión») sigue **activo y visible**; su pedido CHK-1018 está cancelado. **Decisión del propietario (15/12/2026): dejarlo activo** para seguir probando. Retirarlo (borrador o finalizado) antes del piloto: vence el 21/12/2026 22:00 (hora de Bolivia) y un comprador real podría reservarlo. Los datos de cobro de ese local son de relleno. | Media | F1-01 (misma persona) | Baja | Pendiente | Roger — Backend |

**Resultado de F1-02 (17/12/2026, `lvejfwatzdqpzftjraut`).** Migraciones registradas en producción:
01–23 (26 entradas). Avisos de seguridad: **0 ERROR**, 3 tipos de WARN:

- **6 funciones `SECURITY DEFINER` ejecutables por `anon`:** `create_order`, `get_order`,
  `declare_payment`, `cancel_order`, `public_events` y `platform_status`. Son la API de compra sin
  cuenta y es intencional: las de pedido exigen el token privado, `public_events` filtra lo
  publicable y `platform_status` solo da registro abierto, mantenimiento y mensaje.
- **40 funciones `SECURITY DEFINER` ejecutables por `authenticated`:** se revisó el código en vivo;
  todas validan permisos por dentro (`private.owns_event`, `private.is_super_admin`, `auth.uid()`
  o el token del pedido) y todas fijan `search_path = ""`. Intencional; no se cambia nada.
- **Protección de contraseñas filtradas desactivada** (Auth, HaveIBeenPwned). Es un ajuste del
  panel de Supabase (Authentication → Attack Protection) y en Supabase depende del plan (Pro en
  adelante); lo decide el propietario. No bloquea el piloto.

### Fase 2 — Escáner de cámara real

- **Qué queremos:** que el staff valide entradas con la cámara del celular, que es hoy el
  bloqueante principal del producto. El pendiente 1 se divide en tres partes para repartirlo.
- **Antes de empezar:** F1-01 terminada, para tener QR comprados y válidos con los que probar; elegir
  el paquete de lectura de QR de Flutter para web y móvil (decisión técnica pendiente). Las pruebas
  SQL no se corren en producción y `CHECK-DEV` ya no se usa: se ejecutan en un Postgres temporal
  local.
- **En paralelo:** Geraldine hace F2-01a (base de datos) y Roger hace F2-01b y F2-01c (app), sin
  tocar los mismos archivos. También la Fase 3 y las tareas de la Fase 4.
- **Resultado:** un staff escanea con cámara real un QR comprado, el reingreso se rechaza, y
  `SCAN_SIMULATION` queda apagado en la app real (se mantiene en la demo).
  **Punto de unión:** la prueba final con cámara real y un QR real necesita ambas partes
  terminadas; se hace entre los dos al cerrar la fase y no es una tarea de una sola persona.

| ID | Tarea | Prioridad | Dependencias | Dificultad | Estado | Responsable |
|---|---|---|---|---|---|---|
| F2-01a (1) | Backend del escáner: confirmar o ajustar en la base la validación en línea que usará el lector (un QR por persona, sin reingreso, en borrador no se admite) y cubrirla con pruebas SQL de reingreso y de borrador. | Alta | F1-01 | Media | Hecho | Geraldine — Backend y pruebas SQL |
| F2-01b (1) | Frontend del escáner: lector de QR por cámara en la app (web y móvil) conectado a la validación existente. Apagar `SCAN_SIMULATION` en la app real y mantenerlo en la demo. No vender eventos reales sin esto. | Alta | F1-01 | Alta | Hecho | Roger — Frontend |
| F2-01c (1) | Pruebas del escáner en la app: pruebas de widgets y unitarias del lector (con dobles) y del rechazo del reingreso en pantalla; prueba manual con cámara real. | Alta | F2-01b (misma persona) | Media | Parcial | Roger — Pruebas |

**Resultado de F2-01a (23/12/2026).** No hizo falta cambiar la base: `validate_qr` y
`confirm_checkin` ya rechazan el reingreso y no admiten eventos en borrador, y en producción son
iguales a las del repositorio. Se agregó `supabase/tests/24_scanner_door.sql` (28/28, como staff; hoy 33, con la búsqueda del ingreso manual).
Se ejecutó en un Postgres temporal local con Supabase simulado, no en un proyecto de Supabase; no
cubre dos lectores escaneando el mismo QR a la vez.

Para F2-01b: el QR contiene el token tal cual (64 caracteres hexadecimales). `validate_qr` responde
`valid`, `already_used`, `pending_payment`, `cancelled`, `wrong_event`, `invalid` o
`event_inactive`. La base no limita el ingreso por fecha: con el evento activo, un QR se admite cualquier
día.

**Resultado de F2-01b y F2-01c (27/12/2026).** Con datos reales el escáner abre la cámara y valida en
línea; la simulación queda solo en la demo.

- Usa `mobile_scanner`. Donde el navegador no trae lector propio (iPhone, Firefox, Edge en Windows)
  se usa una copia de `zxing-wasm` servida desde la app (`app/web/scanner/`), no un CDN.
- El mismo QR quieto frente a la cámara se valida una vez. Cada rechazo dice su motivo: ya
  registrado, pendiente de pago, cancelada, de otro evento, evento no activo o inexistente.
- Sin permiso, sin cámara o cámara ocupada: lo explica y permite reintentar. La linterna solo
  aparece en la app móvil; los navegadores no la permiten.
- Probado con pruebas automáticas y en Edge con un video de QR como cámara (dos ingresos y un
  reingreso rechazado). **Falta** la prueba con un celular y un QR reales, y compilar para Android
  e iOS.

### Fase 3 — Seguridad e interruptores

- **Qué queremos:** endurecer el acceso y activar las restricciones sin dejar a nadie fuera.
- **Antes de empezar:** F1-01 y F1-02 terminadas; tener a mano la reversión de `docs/despliegue.md`
  (`update public.platform_settings set mfa_required = false` y `commercial_gate = false`).
- **En paralelo:** Roger hace F3-02 y F3-04 (pruebas manuales de acceso). Geraldine hace F3-01 y
  F3-03 (van en cadena) y F3-05. Ninguna tarea de uno depende de otra del otro. También la Fase 2
  y la Fase 4.
- **Resultado:** MFA probado con autenticador real, interruptores activados con la reversión a
  mano, Google validado y los locales reales con datos de cobro.

| ID | Tarea | Prioridad | Dependencias | Dificultad | Estado | Responsable |
|---|---|---|---|---|---|---|
| F3-01 (3) | Datos de cobro de los locales reales. Hoy solo «Local de Revisión» los tiene (de relleno); Bohemio club, pedro locura y Pudor Club no. Sin ellos nadie puede comprar. | Alta | — | Baja | Pendiente | Geraldine — Backend |
| F3-02 (4) | Probar MFA con un autenticador real y, solo entonces, activar `mfa_required`. | Alta | F1-01 | Media | Pendiente | Roger — Pruebas |
| F3-03 (5) | Revisar los locales existentes y activar `commercial_gate` (prueba o plan por local). | Media | F3-01 (misma persona) | Media | Pendiente | Geraldine — Backend |
| F3-04 (6) | Validar Google OAuth manualmente. | Media | — | Media | Pendiente | Roger — Pruebas |
| F3-05 (7) | Corregir el correo con errata (`@gmai.com`) de la cuenta de staff; lo hace el administrador en Personal. | Baja | — | Baja | Pendiente | Geraldine — Frontend |

### Fase 4 — Pulido para compradores y piloto real

- **Qué queremos:** que lo que ve un comprador real sea claro, y después hacer un piloto con un
  local y un evento pequeño, con el equipo presente en puerta.
- **Antes de empezar:** para las tareas de la tabla, nada. Para el **piloto** (no es una tarea
  numerada) hacen falta F2-01 (las tres partes) y la Fase 3 terminadas. Tomar antes las dos
  decisiones del propietario sobre los eventos de referencia y la cancelación (sección 5).
- **En paralelo:** Geraldine hace F4-01, F4-02 (en cadena) y F4-05; Roger hace F4-03 y F4-04. Las
  cinco pueden ir a la vez que las Fases 2 y 3. **Punto de unión:** el piloto lo hacen los dos.
- **Resultado:** catálogo sin contenido vencido ni mensajes contradictorios, reglas de cancelación
  explicadas, y un piloto sin incidentes con la lista de fallos anotada.

| ID | Tarea | Prioridad | Dependencias | Dificultad | Estado | Responsable |
|---|---|---|---|---|---|---|
| F4-01 (22) | UI/UX: el catálogo muestra a la vez «Todavía no hay eventos públicos» y 12 «eventos de referencia» con fechas del 27 al 29/11/2026, ya pasadas, bajo «Cartelera de las capturas». Retirarlos, actualizar fechas o dejarlos solo en la demo. | Alta | Decisión del propietario | Baja | Hecho | Geraldine — Frontend |
| F4-02 (23) | UI/UX: la tarjeta de un evento de referencia dice «sin venta habilitada» pero su detalle ofrece «Probar compra». Unificar el mensaje. | Media | F4-01 (misma persona) | Baja | Hecho | Geraldine — Frontend |
| F4-03 (24) | UI/UX: «No se pudo cargar el catálogo» es genérico y solo ofrece «Reintentar». Distinguir sin conexión, base caída y configuración errónea. | Media | — | Baja | Hecho | Roger — Frontend |
| F4-04 (25) | Flujo: los eventos terminados siguen en estado `active` («Noche de Revisión», terminó el 6/12; «Fiesta de Revisión», el 13/12). Pasan a «finalizado» solos o se avisa al administrador. *A confirmar:* cómo los muestra su panel y si ya existe un cierre automático. | Media | — | Media | Hecho | Roger — Backend |
| F4-05 (26) | Flujo/UX: tras «Ya pagué» el comprador ya no puede cancelar. Probablemente es intencional (el pago informado conserva el cupo), pero deja sin salida a quien se equivoca. Decidido el 26/12/2026: la regla se mantiene y la pantalla la explica. Si hubo un error, el administrador o un verificador de pagos rechaza el pedido desde la app. | Media | — | Media | Hecho | Geraldine — Backend y Frontend |

**Resultado (24/12/2026).**

- **F4-01 y F4-02:** el catálogo real ya no muestra eventos ficticios. Quedan en
  `eventos.html?demo`, con fechas que se calculan desde el día actual (los afiches traen impresa la
  fecha original), y con un solo mensaje: son de demostración y no se venden.
- **F4-05:** la pantalla explica la regla (tras «Ya pagué» no se cancela desde el sitio). El
  administrador o un verificador de pagos puede rechazar el pedido desde la app, con un motivo, y eso
  libera las entradas. El 26/12/2026 se decidió mantenerla.
- **F4-03 (27/12/2026):** el catálogo distingue sin internet (y carga solo al volver), sin poder
  conectar, servicio que no responde y error de configuración del sitio. En local indica además a qué
  base apunta `config.local.json`.

Estos cambios del sitio llegan a los compradores cuando se publiquen en Vercel.

**F4-04 (27/12/2026).** No existe cierre automático. Se eligió avisar y no cerrar solo: cerrar es
definitivo y un evento puede alargarse.

- El administrador ve «Un evento ya terminó y sigue abierto» en el inicio y en el detalle, y la etiqueta
  «Terminó» en la lista. Lo cierra con el botón «Cerrar evento» que ya existía.
- Un evento terminado no cuenta como activo en el inicio. El staff deja de verlo 12 horas después de su
  hora de fin. Sin cambios en la base.

### Fase 5 — Funcionalidad de operación

- **Qué queremos:** cubrir lo que falta para operar a diario, priorizado según lo que enseñe el
  piloto.
- **Antes de empezar:** el piloto de la Fase 4 hecho. Elegir proveedor de correo (para F5-01).
- **En paralelo:** Roger hace F5-02, F5-03 y F5-05; Geraldine hace F5-01 y F5-04. No hay
  dependencias entre ellas dentro de la fase. F5-03 y F5-04 tocan probablemente las mismas
  pantallas de staff que F2-01b (de Roger): F5-04 es de Geraldine, así que conviene que ella lea
  antes lo que Roger dejó en la Fase 2.
- **Resultado:** avisos por correo, recuperación de contraseña y herramientas de caja e ingreso
  manual en uso; el modo offline decidido con datos del piloto.

| ID | Tarea | Prioridad | Dependencias | Dificultad | Estado | Responsable |
|---|---|---|---|---|---|---|
| F5-01 (9) | Envío de avisos de vencimiento por correo (7, 3 y 1 días y al vencer). Código listo; falta proveedor. | Media | Decisión de proveedor de correo | Media | Parcial | Geraldine — Backend |
| F5-02 (10) | Recuperación de contraseña. | Media | — | Media | Parcial | Roger — Frontend |
| F5-03 (11) | Ventas presenciales por staff y cierre de caja. | Media | Piloto; F2-01b (misma persona) | Alta | Parcial | Roger — Backend y Frontend |
| F5-04 (12) | Pantalla de ingreso manual y carga masiva CSV. | Media | F2-01b (de la otra persona, fase anterior), solo para el ingreso manual | Media | Hecho | Geraldine — Frontend |
| F5-05 (13) | Operación offline. La decisión actual es validar solo en línea; solo si el piloto demuestra que la conexión en puerta es un problema real. | Baja | Piloto | Alta | Pendiente | Roger — Backend y Frontend |

**Avance de F5-04 (26/12/2026): carga por CSV.** En el detalle del evento, «Generar tickets» →
«Carga masiva CSV» (solo en la versión web).

- Columnas: `nombre` (obligatoria), `telefono`, `categoria` y `pagado`; hasta 500 invitados por
  archivo. Hay plantilla para descargar. Admite `;`, `,` o tabulador y los CSV de Excel.
- Primero revisa todo el archivo; con algún error no emite nada y señala la línea. Avisa de
  repetidos y de quien ya tiene entrada en el evento.
- Emite con `create_ticket`, la misma función de la emisión de a una: respeta cupos, aforo y límite
  del plan. No hubo cambios en la base.
- El QR solo existe al emitir (la base guarda su huella). Al terminar, o si se detiene a mitad, se
  descarga un archivo HTML con los QR para imprimir o enviar; quien lo tenga puede entrar.

**F5-04, ingreso manual (27/12/2026).** El staff con permiso de escaneo tiene «Ingreso manual» en sus
eventos y «Sin QR» en el escáner: busca por nombre, confirma y registra.

- Usa `search_tickets` y `confirm_checkin`, que ya existían; no hubo cambios en la base. Se ven los 4
  últimos dígitos del teléfono para distinguir a personas con el mismo nombre.
- Una entrada sin pagar se avisa: hay que cobrarla antes y queda pagada a nombre de quien la registró.
  No muestra el importe, porque la búsqueda de la base no lo entrega.

**F5-01 (29/12/2026): código y pruebas listos; falta el proveedor de correo.** La cola de avisos ya
funcionaba (migración 19); la 25 y la Edge Function `send-notices` agregan el envío, con Resend o Brevo.

- Cada aviso llega al correo del administrador del local, con la fecha y hora exactas del vencimiento.
- Un envío fallido se reintenta con espera creciente. Si ya salió un aviso más nuevo, o pasaron 3 días, el
  viejo no se envía. No se escribe a locales con plan, suspendidos o con el correo sin confirmar.
- Mientras `commercial_gate` esté apagado, el correo no dice que se bloquean las ventas.
- Probado con cola y proveedor simulados. **Falta:** elegir proveedor y dominio, aplicar la migración 25,
  desplegar la función, activarla ([configuracion-auth.md](configuracion-auth.md), sección 6) y ver llegar un
  correo real.

**F5-02 (27/12/2026).** «¿Olvidaste tu contraseña?» envía un enlace por correo; al abrirlo se crea la
contraseña nueva, se cierran todas las sesiones y se entra con ella.

- No dice si el correo tiene cuenta. El enlace solo sirve en el navegador donde se pidió.
- Con segundo factor activo pide también el código del autenticador.
- Probado con un servidor simulado. **Falta** probarlo con un correo real: requiere el SMTP propio y
  revisar las direcciones permitidas ([configuracion-auth.md](configuracion-auth.md), secciones 2 y 3).

**Exportar tickets (27/12/2026).** El botón «Exportar CSV» de Tickets, que era un aviso de «próximamente»,
descarga todos los tickets del local con teléfono, evento, estado, pago y hora de ingreso (solo web).

**F5-03 (28/12/2026): migración 24 aplicada en producción; falta publicar la app y probarla con un evento
real.** Funciones idénticas a las del repositorio, tablas sin acceso directo y 0 avisos de seguridad ERROR
(5 WARN más del tipo ya revisado en F1-02, por las 5 funciones nuevas). El staff con
permiso «Vender en puerta» (antes «Emitir entradas», que no hacía nada) tiene «Venta en puerta» en sus
eventos.

- Abre su caja con el efectivo inicial, vende por categoría en efectivo o por QR/transferencia y entrega el
  QR en pantalla o registra el ingreso en el acto. Respeta cupos, aforo y límite del plan.
- Si se corta la conexión, reintentar la misma venta no emite otra entrada.
- Los cobros en puerta (ingreso manual de una entrada sin pagar) entran a la caja abierta como efectivo.
- Al cerrar cuenta el efectivo; si no cuadra, exige un motivo. Una caja cerrada no se modifica. El
  administrador ve todas las cajas en el detalle del evento y puede cerrar una olvidada.
- Sin devoluciones: cancelar una entrada vendida no descuenta la caja; la diferencia se explica al cerrar.

### Fase 6 — Calidad y cierre

- **Qué queremos:** dejar el proyecto probado, ordenado y reproducible, y cerrar el entorno
  temporal.
- **Antes de empezar:** nada para la mayoría; F6-09 exige todo lo anterior estable y la
  confirmación expresa del propietario.
- **En paralelo:** Roger hace F6-01, F6-03, F6-05 y F6-09; Geraldine hace F6-02, F6-04, F6-06,
  F6-07 y F6-08. Las cadenas F6-01 → F6-09 y F6-02 → F6-04 quedan cada una con una sola persona.
  **F6-01 puede adelantarse** a cualquier fase si se necesita probar el sitio en local.
  **Punto de unión:** F6-09 cierra el proyecto y depende del trabajo de los dos; la hace Roger
  solo cuando Geraldine confirme que sus tareas de la fase están cerradas.
- **Resultado:** pruebas actualizadas y con integración continua, local apuntando a una base
  válida, árbol de archivos limpio y `CHECK-DEV` eliminado.

| ID | Tarea | Prioridad | Dependencias | Dificultad | Estado | Responsable |
|---|---|---|---|---|---|---|
| F6-01 (21) | Config local desactualizada (hallado el 15/12/2026): `website/config.local.json` y `app/env/dev.json` apuntan a `CHECK-DEV`, que ya no se usa (está pausado y su dominio no resuelve). En local el catálogo no carga y no se puede comprar. Decidir a qué base apuntar (producción con cuidado, o demo) y actualizar la nota del README. **Resuelto (27/12/2026):** en local se lee el catálogo real, solo lectura y con la compra desactivada (sin `config.local.json`); la app usa la base real por defecto o la demo. | Alta | Decisión del propietario | Baja | Hecho | Roger — Backend |
| F6-02 (14) | Actualizar `website/tests/navigation.mjs`, escrita para el sitio anterior, a `organizadores.html`. | Media | — | Media | Hecho | Geraldine — Pruebas |
| F6-03 (15) | En la app, el botón «adelante» del navegador no recupera la pantalla tras retroceder. Mismo origen (27/12/2026): al entrar por un enlace con `?code=` (recuperar contraseña) Flutter registra un error de historial en la consola; no impide continuar. **Pospuesto (27/12/2026):** exige cambiar el sistema de navegación de toda la app (acceso, escáner y diálogos incluidos); no conviene arriesgarlo antes del piloto. | Baja | Piloto | Media | Pendiente | Roger — Frontend |
| F6-04 (16) | Integración continua y pruebas de extremo a extremo con sesiones reales. | Media | F6-02 (misma persona) | Alta | Parcial | Geraldine — Pruebas |
| F6-05 (17) | Automatizar el despliegue de la demo pública (hoy se redespliega a mano). Preparado (27/12/2026) en `.github/workflows/demo.yml`: al cambiar la app en `main`, prueba, compila y publica la demo. **Falta** crear un token de Vercel y guardarlo en GitHub como secreto `VERCEL_TOKEN`; sin él no publica. Sin ejecutar todavía. | Baja | — | Baja | Parcial | Roger — Backend |
| F6-06 (18) | La pantalla `/comprar` de la app seguía sin enlace. Decidido el 25/12/2026: no se elimina; redirige a `eventos.html` del sitio (conserva el evento) y solo la demo mantiene la compra simulada. | Baja | — | Baja | Hecho | Geraldine — Frontend |
| F6-07 (19) | Archivos sin versionar en la raíz: `.claude/`, `scripts/`, 3 CSV y `app/resultado_pruebas.txt` (log sin valor). Decidir si se versionan o se ignoran. | Baja | — | Baja | Hecho | Geraldine — Repositorio |
| F6-08 (27) | Accesibilidad: dos enlaces «Ver detalles» por tarjeta (uno con nombre accesible y otro genérico) y título del evento repetido en el detalle. | Baja | — | Baja | Hecho | Geraldine — Frontend |
| F6-09 (20) | Eliminar `CHECK-DEV` (`xcvmdtaxymuvudppmqjs`, hoy pausado). **Solo con confirmación expresa** del propietario; no es `lvejfwatzdqpzftjraut` (producción). Borrar también `app/env/dev.json` local. | Baja | F6-01 (misma persona); todo lo anterior estable (incluye tareas de Geraldine) | Baja | Pendiente | Roger — Backend |

**Resultado (24/12/2026).**

- **F6-02:** `navigation.mjs` prueba la entrada y `organizadores.html`.
- **F6-04 (parcial):** `.github/workflows/pruebas.yml` corre las pruebas SQL (Postgres temporal,
  `supabase/tests/local/`), las del sitio y las de la app. Faltan las de extremo a extremo con
  sesiones reales, que necesitan un proyecto de Supabase que no sea producción.
- **F6-07:** `.claude/`, `scripts/`, los CSV y el log quedan ignorados; no se borró nada.
- **F6-08:** un solo enlace accesible por tarjeta y el título ya no se repite en el detalle.

### Resumen del orden

| Fase | Objetivo | Riesgo | Depende de |
|---|---|---|---|
| 1 | Verificar producción | Bajo | — |
| 2 | Escáner de cámara | Medio | F1-01 |
| 3 | Seguridad e interruptores | Alto (afecta usuarios) | F1-01, F1-02 |
| 4 | Pulido y piloto real | Medio | Tareas: nada. Piloto: Fases 2 y 3 |
| 5 | Funcionalidad de operación | Medio | Piloto |
| 6 | Calidad y cierre | Bajo | F6-09 exige lo anterior |

Las fases 2, 3 y las tareas de la 4 pueden avanzar a la vez entre personas distintas; el piloto de
la 4 exige las dos primeras.

No se probaron aún: aprobación o rechazo por el administrador, emisión y vista del QR, ni el
aspecto en celular del flujo de compra real (la prueba simulada sí lo cubre, sin desplazamiento
horizontal).

### Responsables

Desde el 27/12/2026 ya no hay reparto entre Roger y Geraldine: todas las tareas las lleva la persona
propietaria. Los nombres que quedan en las tablas y en «En paralelo» son históricos.

## 5. Decisiones que dependen del propietario

**Ya decidido (26/12/2026):** tras «Ya pagué» el comprador no puede cancelar; el local puede rechazar
el pedido (F4-05).

**Ya decidido (25/12/2026):** la compra es solo en el sitio; `/comprar` de la app redirige allí (F6-06).

**Ya decidido (24/12/2026):** los eventos de referencia del sitio quedan solo en la demostración.

**Ya decidido (23/12/2026):** `CHECK-DEV` no se usa; solo se trabaja con la base real
(`lvejfwatzdqpzftjraut`), que no se modifica sin autorización. Falta decidir cuándo se elimina el
proyecto pausado (F6-09).

- Orden entre las fases 2 y 3 si hay prisa por un primer evento.
- Si el offline entra en alcance o queda fuera (F5-05).
- Qué proveedor de correo usar para los avisos (F5-01).
- Cuándo y si se elimina `CHECK-DEV` (F6-09).
