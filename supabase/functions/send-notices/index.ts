// Envía por correo los avisos de vencimiento de la prueba. La llama `pg_cron`, no la app:
// se despliega sin verificación de JWT y exige el encabezado `x-notices-secret`.
// Configuración y activación: docs/configuracion-auth.md, sección 6.
import { createClient } from 'jsr:@supabase/supabase-js@2';
import { handle, type Notice } from './notices.ts';

const env = (name: string) => Deno.env.get(name) ?? '';

Deno.serve((req) => {
  const db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'));
  return handle(req, {
    secret: env('NOTICES_SECRET'),
    provider: env('EMAIL_PROVIDER'),
    apiKey: env('EMAIL_API_KEY'),
    from: env('EMAIL_FROM'),
    replyTo: env('EMAIL_REPLY_TO'),
    appUrl: env('APP_URL'),
  }, {
    async claim() {
      const { data, error } = await db.rpc('claim_trial_notice');
      if (error) throw new Error(error.message);
      return data as Notice | null;
    },
    async finish(n, failure) {
      const { error } = await db.rpc('finish_trial_notice', { p_venue_id: n.venue_id, p_kind: n.kind, p_error: failure });
      if (error) throw new Error(error.message);
    },
  });
});
