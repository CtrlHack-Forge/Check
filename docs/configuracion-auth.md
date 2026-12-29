# Configuración de Supabase Auth (panel)

Estos ajustes **no se pueden aplicar con migraciones**: se hacen en el panel de cada proyecto.
Se aplican directamente en producción (`CHECK-DEV` ya no se usa): anota el valor anterior de cada
ajuste para poder revertirlo.

## 1. Código OTP en el registro

1. Authentication → **Email Templates → Confirm signup**.
2. Sustituye el enlace (`{{ .ConfirmationURL }}`) por el código:

```html
<h2>Confirma tu correo en CHECK</h2>
<p>Escribe este código en la aplicación:</p>
<p style="font-size:28px;letter-spacing:6px"><strong>{{ .Token }}</strong></p>
<p>Si no creaste una cuenta, ignora este mensaje.</p>
```

3. **No cambies** las plantillas de recuperación de contraseña, cambio de correo ni invitación.
4. Authentication → Providers → Email: **Confirm email** activado. Anota la longitud del código
   (*Email OTP Length*, la app acepta 6–10) y su vigencia (*Email OTP Expiration*).

> Orden en producción: publica primero la app con la pantalla de código y después cambia la
> plantilla. La pantalla conserva «Ya confirmé con el enlace» para la transición.

## 2. Envío de correo (SMTP) — necesario para usuarios reales

Según la documentación de Supabase, el servicio de correo incluido **solo entrega a direcciones
del equipo del proyecto**, con un límite muy bajo por hora, y no es para producción. Para pruebas
usa tu propio correo de miembro del equipo.

Para usuarios reales hay que configurar **SMTP propio** (Authentication → SMTP Settings). Opciones
con nivel gratuito a evaluar (verifica sus condiciones vigentes; ninguna se contrató): Resend,
Brevo, Amazon SES, SendGrid. Requieren un dominio verificado. El mismo proveedor puede enviar los
avisos de vencimiento de la prueba (tabla `trial_notifications`).

## 3. Contraseñas

Authentication → Providers → Email → **Minimum password length: 8**. No exijas clases de
caracteres (se permiten frases). *Leaked password protection* requiere plan Pro: no se contrató.

**Recuperación:** la app usa la plantilla *Reset password* original, con su enlace
(`{{ .ConfirmationURL }}`). El enlace vuelve a la dirección de la app, que debe estar en
Authentication → URL Configuration → **Redirect URLs**; si no está, Supabase usa la *Site URL*.

## 4. MFA (TOTP)

Authentication → **Multi-Factor**: TOTP habilitado (registro y verificación). Después de validar
el OTP y publicar la app, activa la exigencia en la base:

```sql
update public.platform_settings set mfa_required = true where id;
-- Revertir: update public.platform_settings set mfa_required = false where id;
```

## 5. Google OAuth

1. Google Cloud Console → *APIs & Services → Credentials → Create credentials → OAuth client ID*,
   tipo **Web application**. Configura la pantalla de consentimiento (en pruebas, añade los
   correos como *Test users*).
2. **Authorized redirect URI:**
   `https://lvejfwatzdqpzftjraut.supabase.co/auth/v1/callback`
3. **Authorized JavaScript origins:** `http://localhost:3000` (pruebas en local) y
   `https://check-demo-three.vercel.app` (app real actual).
4. Supabase → Authentication → Providers → **Google**: pega el *Client ID* y el *Client Secret*
   (el secreto solo va aquí, nunca en el repositorio).
5. Supabase → Authentication → URL Configuration: *Site URL* con la URL de la app y en
   *Redirect URLs* los orígenes anteriores y `io.supabase.check://login-callback/`.

### Validación manual (requiere a una persona)

Con `flutter run -d chrome --web-port 3000` (usa la base real: entra solo con cuentas de prueba
propias):

| Caso | Acción | Resultado esperado |
|---|---|---|
| Usuario nuevo | «Registrarme con Google» | Pide completar datos → panel del local |
| Perfil completo | Cerrar sesión y «Continuar con Google» | Entra directo al panel, sin selector |
| Perfil incompleto | Cerrar la pestaña en «Completar perfil» y volver a entrar | Vuelve a pedir los datos |
| Cancelación | Cerrar o rechazar en Google | Mensaje de error, sin sesión |
| Persistencia | Recargar la página | La sesión se mantiene |
| Con MFA activo | Entrar como administrador | Pide el autenticador antes del panel |

## 6. Avisos de vencimiento por correo (F5-01)

Requiere el dominio verificado en el proveedor (sección 2) y, en este orden:

1. Aplicar la migración 25.
2. Desplegar la Edge Function `send-notices` **sin verificación de JWT** (la protege su propio secreto).
3. Edge Functions → Secrets (nunca en el repositorio):

   | Secreto | Valor |
   |---|---|
   | `EMAIL_PROVIDER` | `resend` o `brevo` |
   | `EMAIL_API_KEY` | Clave del proveedor, con permiso solo de envío si lo ofrece |
   | `EMAIL_FROM` | Dirección del dominio verificado |
   | `EMAIL_REPLY_TO` | Opcional: correo que alguien lea; el aviso invita a responder |
   | `APP_URL` | Opcional: dirección de la app, para el enlace |
   | `NOTICES_SECRET` | Texto largo al azar |

4. Activar la extensión `pg_net` y programar la llamada, con el mismo `NOTICES_SECRET`:

```sql
create extension if not exists pg_net;
select vault.create_secret('<NOTICES_SECRET>', 'notices_secret');
select cron.schedule('send-notices', '*/10 * * * *', $$
  select net.http_post(
    url := 'https://lvejfwatzdqpzftjraut.supabase.co/functions/v1/send-notices',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-notices-secret',
      (select decrypted_secret from vault.decrypted_secrets where name = 'notices_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 120000)
$$);
-- Detener: select cron.unschedule('send-notices');
```

El secreto solo permite adelantar el envío de avisos que ya tocaban; no da acceso a datos.

Revisar los resultados (`sent`, `failed`, `skipped` o `pending` con su `last_error`):

```sql
select v.name, n.kind, n.email_status, n.attempts, n.last_error, n.sent_at
from public.trial_notifications n join public.venues v on v.id = n.venue_id order by n.due_at desc;
```
